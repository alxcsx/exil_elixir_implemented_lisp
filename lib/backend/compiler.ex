defmodule Backend.Compiler do
  @moduledoc """
  **Como gera bytecode?** Pede as formas ao emissor e chama `:compile.forms`.

  **Compilar sempre executa o programa?** A execução carrega o bytecode e inicializa o módulo. A exportação retorna o binário sem inicializar.
  """
  alias Backend.{Beam, Emitter, Runtime}
  alias Core.{AST, Env, RuntimeEnv}

  def new_context(env \\ nil), do: RuntimeEnv.from_compile_env(env || Pipeline.base_env())

  def run(ast, %Env{} = env) do
    with {:ok, result, runtime} <- run(ast, RuntimeEnv.from_compile_env(env)) do
      {:ok, result, %{env | runtime_env: runtime}}
    end
  end

  def run(ast, %RuntimeEnv{} = env) do
    try do
      {value, runtime} = eval(ast, env)
      {:ok, value, runtime}
    rescue
      error in [RuntimeError, ArithmeticError] -> {:error, Exception.message(error)}
    end
  end

  def eval(ast, %Env{} = env) do
    {value, runtime} = eval(ast, RuntimeEnv.from_compile_env(env))
    {value, %{env | runtime_env: runtime}}
  end

  def eval(ast, %RuntimeEnv{} = env) do
    module = as_module(ast, env)

    forms = Emitter.forms(module, :exil)
    {forms, constants} = execution_forms(forms)
    digest = :erlang.md5(:erlang.term_to_binary(forms))

    Runtime.with_linked_definitions(env, fn ->
      if contains_closure?(forms) do
        load_persistent(module.name, forms, digest).init(env, constants)
      else
        execute_transient(forms, digest, env, constants)
      end
    end)
  end

  def abstract(%AST.Module{} = module) do
    Emitter.forms(module, beam_module_name(module.name), scoped: true)
  end

  # Escapar cada separador lógico em um nome de átomo reversível mantém o BEAM
  # em um único segmento de arquivo e evita colisões com nomes contendo '%'.
  defp beam_module_name(logical_name) do
    encoded = URI.encode(Atom.to_string(logical_name), &URI.char_unreserved?/1)
    String.to_atom("exil." <> encoded)
  end

  def artifact(%AST.Module{} = module) do
    forms = abstract(module)
    {:attribute, _, :module, name} = Enum.find(forms, &match?({:attribute, _, :module, _}, &1))

    with {:ok, binary} <- compile(name, forms) do
      {:ok, %{name: name, binary: binary, forms: forms}}
    end
  end

  defp as_module(%AST.Module{} = module, _env), do: module

  defp as_module(ast, env) do
    %AST.Module{name: env.current_module || :__main__, body: List.wrap(ast)}
  end

  @persistent_limit 4096
  @transient_depth {__MODULE__, :transient_depth}
  @transient_slots 16
  @max_transient_depth 16

  # Sem fun local, a avaliação não pode devolver uma referência a código do
  # módulo gerado. Os slots temporários podem então receber outras entradas.
  defp execute_transient(forms, digest, env, constants) do
    depth = Process.get(@transient_depth, 0)

    if depth >= @max_transient_depth do
      raise "limite de avaliações BEAM temporárias aninhadas excedido"
    end

    slot = :erlang.phash2(digest, @transient_slots)
    name = String.to_atom("exil.transient.#{depth}.#{slot}")
    Process.put(@transient_depth, depth + 1)

    try do
      :global.trans({{__MODULE__, name}, self()}, fn ->
        if :code.is_loaded(name) == false or name.code_key() != digest do
          if not :code.soft_purge(name), do: raise("código BEAM temporário ainda está em uso")

          forms =
            Enum.map(forms, fn
              {:attribute, line, :export, exports} ->
                {:attribute, line, :export, [{:code_key, 0} | exports]}

              form ->
                form
            end)

          clause = {:clause, 1, [], [], [:erl_parse.abstract(digest, 1)]}
          load!(name, forms ++ [{:function, 1, :code_key, 0, [clause]}])
        end

        name.init(env, constants)
      end)
    after
      if depth == 0,
        do: Process.delete(@transient_depth),
        else: Process.put(@transient_depth, depth)
    end
  end

  # Fechamentos podem sobreviver à entrada do REPL em que foram criados.
  # Versões diferentes têm identidades próprias e código idêntico é reutilizado.
  defp load_persistent(logical_name, forms, digest) do
    module_name = "exil.#{logical_name}.#{Base.encode16(digest, case: :lower)}"

    case loaded_module(module_name) do
      nil ->
        :global.trans({{__MODULE__, :persistent_modules}, self()}, fn ->
          loaded_module(module_name) || allocate_module(module_name, forms)
        end)

      name ->
        name
    end
  end

  defp loaded_module(module_name) do
    try do
      name = String.to_existing_atom(module_name)
      if :code.is_loaded(name) != false, do: name
    rescue
      ArgumentError -> nil
    end
  end

  defp allocate_module(module_name, forms) do
    count =
      Enum.count(:code.all_loaded(), fn {name, _} ->
        label = Atom.to_string(name)
        String.starts_with?(label, "exil.") and not String.starts_with?(label, "exil.transient.")
      end)

    if count >= @persistent_limit, do: raise("limite de módulos BEAM com fechamentos excedido")
    name = String.to_atom(module_name)
    load!(name, forms)
    name
  end

  defp load!(name, forms) do
    forms =
      Enum.map(forms, fn
        {:attribute, line, :module, _} -> {:attribute, line, :module, name}
        form -> form
      end)

    with {:ok, binary} <- compile(name, forms),
         :ok <- Beam.Loader.load_bytecode(name, binary) do
      :ok
    else
      {:error, reason} when is_binary(reason) -> raise reason
      {:error, reason} -> raise "não foi possível carregar #{name}: #{inspect(reason)}"
    end
  end

  defp contains_closure?({:fun, _, _}), do: true
  defp contains_closure?({:named_fun, _, _, _}), do: true
  defp contains_closure?(tuple) when is_tuple(tuple), do: contains_closure?(Tuple.to_list(tuple))
  defp contains_closure?(list) when is_list(list), do: Enum.any?(list, &contains_closure?/1)
  defp contains_closure?(_), do: false

  # IDs do solver são dados de cada execução, não uma razão para criar outro
  # módulo BEAM. Mantemos os IDs reais em um parâmetro capturado pelos funs.
  defp execution_forms(forms) do
    {forms, keys} =
      Enum.map_reduce(forms, %{}, fn
        {:attribute, annotation, :export, [init: 1]}, keys ->
          {{:attribute, annotation, :export, [init: 2]}, keys}

        {:function, annotation, :init, 1, [{:clause, clause, args, guards, body}]}, keys ->
          {body, keys} = lift_inference_ids(body, keys)
          arguments = args ++ [{:var, annotation, :_Constants}]
          {{:function, annotation, :init, 2, [{:clause, clause, arguments, guards, body}]}, keys}

        form, keys ->
          {form, keys}
      end)

    constants = keys |> Enum.sort_by(&elem(&1, 1)) |> Enum.map(&elem(&1, 0)) |> List.to_tuple()
    {forms, constants}
  end

  defp lift_inference_ids({:tuple, line, [{:atom, _, :infer} = tag, {:integer, _, id}]}, keys) do
    keys = Map.put_new_lazy(keys, id, fn -> map_size(keys) + 1 end)
    index = :erl_parse.abstract(Map.fetch!(keys, id), line)
    remote = {:remote, line, {:atom, line, :erlang}, {:atom, line, :element}}
    value = {:call, line, remote, [index, {:var, line, :_Constants}]}
    {{:tuple, line, [tag, value]}, keys}
  end

  defp lift_inference_ids(tuple, keys) when is_tuple(tuple) do
    {list, keys} = lift_inference_ids(Tuple.to_list(tuple), keys)
    {List.to_tuple(list), keys}
  end

  defp lift_inference_ids(list, keys) when is_list(list),
    do: Enum.map_reduce(list, keys, &lift_inference_ids/2)

  defp lift_inference_ids(term, keys), do: {term, keys}

  defp compile(name, forms) do
    case :compile.forms(forms, [:binary, :return_errors, :return_warnings]) do
      {:ok, ^name, binary, warnings} ->
        if warnings != [], do: IO.warn("avisos ao gerar #{name}: #{format_diagnostics(warnings)}")
        {:ok, binary}

      {:error, errors, warnings} ->
        {:error, "falha ao gerar #{name}: #{format_diagnostics(errors ++ warnings)}"}
    end
  end

  defp format_diagnostics(groups) do
    for {file, diagnostics} <- groups, {location, reporter, detail} <- diagnostics do
      "#{file}:#{inspect(location)}: #{reporter.format_error(detail)}"
    end
    |> Enum.join("\n")
  end
end
