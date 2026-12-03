defmodule Pipeline do
  @moduledoc """
  Orquestra o pipeline de compilação:

      Código Fonte
          │
          ▼  1. Parse (Parser.Lexer -> Parser.SyntaxAnalyzer)
      AST Bruta
          │
          ▼  2. Plano de módulos (Midfield.Modules.Plan)
      Módulos & Plano de Compilação
          │
          ▼  3. Expansão de macros (Midfield.Macros.MacroExpander)
      AST Expandida
          │
          ▼  4. Normalização (Midfield.Desugar.Desugar)
      AST Normalizada
          │
          ▼  5. Verificação de tipos (Midfield.Check.TypeChecker)
      AST Tipada
          │
          ▼  6. Backend (Backend.Compiler)
      Resultado da Execução / Bytecode
  """

  alias Core.Env
  alias Midfield.Constants.SourceFiles

  @default_std SourceFiles.stdlib_dir()
  @prelude_file SourceFiles.prelude_file()

  def base_env do
    base_compile_env = %{Env.new() | runtime_env: %Core.RuntimeEnv{}}
    {:ok, _, env} = run_file(@prelude_file, env: base_compile_env, std: nil)
    env
  end

  def run(source), do: run(source, [])

  def run(source, opts) when is_list(opts) do
    opts = Keyword.put_new(opts, :std, default_std())
    env = Keyword.get_lazy(opts, :env, &base_env/0)

    with {:ok, forms} <- Parser.parse(source),
         {:ok, plan, env} <- Midfield.Modules.Plan.build_plan(forms, env, opts),
         {:ok, results, env} <- compile_plan(plan, env) do
      {:ok, results, %{env | file: nil}}
    end
  end

  @doc "Lê o arquivo e compila com o env apontando para ele."
  def run_file(path, opts \\ []) do
    path = Path.expand(path)
    opts = Keyword.put_new(opts, :std, default_std())

    with {:ok, source} <- File.read(path) do
      env = Keyword.get_lazy(opts, :env, &base_env/0)
      run(source, Keyword.put(opts, :env, %{env | file: path}))
    end
  end

  @doc "Expande a fonte para inspeção, sem executar suas formas ordinárias."
  def expand(source, opts \\ []) do
    opts = Keyword.put_new(opts, :std, default_std())
    env = Keyword.get_lazy(opts, :env, &base_env/0)
    mode = Keyword.get(opts, :expansion, :full)

    with {:ok, forms} <- Parser.parse(source),
         {:ok, plan, planned_env} <- Midfield.Modules.Plan.build_plan(forms, env, opts) do
      inspect_plan(
        plan,
        planned_env,
        env.file,
        mode,
        Keyword.get(opts, :include_dependencies, false)
      )
    end
  end

  @doc "Inspeciona a expansão de um arquivo e resolve seus imports como na compilação."
  def expand_file(path, opts \\ []) do
    path = Path.expand(path)

    case File.read(path) do
      {:ok, source} ->
        env = Keyword.get_lazy(opts, :env, &base_env/0)
        expand(source, Keyword.put(opts, :env, %{env | file: path}))

      {:error, reason} ->
        {:error, "não foi possível ler #{path}: #{:file.format_error(reason)}"}
    end
  end

  defp inspect_plan(plan, env, entry_path, mode, include_dependencies?) do
    entry_name =
      case Elixir.List.last(plan) do
        {module, _} -> module.name
        nil -> env.current_module
      end

    Enum.reduce_while(plan, {:ok, [], env}, fn {module, path}, {:ok, results, current} ->
      shown? = include_dependencies? or path == entry_path
      module_mode = if mode == :once and not shown?, do: :full, else: mode
      module_env = module_compile_env(module, current, module.name == entry_name)

      case Midfield.Macros.MacroExpander.inspect_module(module, module_env, module_mode) do
        {:ok, expanded, next} ->
          next = %{
            next
            | current_module: current.current_module,
              file: current.file,
              imports: current.imports,
              aliases: current.aliases
          }

          next = Env.mark_defined(next, module.name)
          next = if path, do: Env.mark_loaded(next, path), else: next
          results = if shown?, do: [expanded | results], else: results
          {:cont, {:ok, results, next}}

        {:error, _} = error ->
          {:halt, error}
      end
    end)
    |> case do
      {:ok, reversed, _env} -> {:ok, Enum.reverse(reversed)}
      {:error, _} = error -> error
    end
  end

  defp default_std do
    if File.dir?(@default_std), do: @default_std, else: nil
  end

  @doc """
  Compila um módulo através das fases:
  3. Expansão de macros -> 4. Normalização -> 5. Verificação de tipos -> 6. Backend
  """
  def compile_module(module, _mode, env, opts \\ []) do
    is_entry = Keyword.get(opts, :is_entry, module.name == (env.current_module || :__main__))

    module_env = module_compile_env(module, env, is_entry)

    with {:ok, expanded, module_env} <- Midfield.Macros.MacroExpander.run(module, module_env),
         {:ok, desugared} <- Midfield.Desugar.Desugar.run(expanded),
         {:ok, typed_ast, module_env} <- Midfield.Check.TypeChecker.run(desugared, module_env),
         {:ok, result, module_env} <- Backend.Compiler.run(typed_ast, module_env) do
      {:ok, result, module_env}
    end
  end

  defp module_compile_env(module, env, is_entry) do
    %{
      Env.new(env)
      | current_module: module.name,
        file: module.meta[:file],
        imports: if(is_entry, do: env.imports, else: []),
        aliases: if(is_entry, do: env.aliases, else: %{}),
        runtime_env: env.runtime_env
    }
  end

  # --  Helpers

  defp compile_plan(plan, env) do
    entry_module =
      case List.last(plan) do
        {%Core.AST.Module{name: name}, _} -> name
        _ -> env.current_module || :__main__
      end

    Enum.reduce_while(plan, {:ok, [], env}, fn {module, path}, {:ok, acc, current_env} ->
      is_entry = module.name == entry_module

      case compile_module(module, :beam, current_env, is_entry: is_entry) do
        {:ok, result, mod_env} ->
          new_env =
            if is_entry do
              mod_env
            else
              %{
                mod_env
                | current_module: current_env.current_module,
                  file: current_env.file,
                  imports: current_env.imports,
                  aliases: current_env.aliases
              }
            end

          new_env = Env.mark_defined(new_env, module.name)
          new_env = if path, do: Env.mark_loaded(new_env, path), else: new_env
          {:cont, {:ok, [result | acc], new_env}}

        {:error, _} = error ->
          {:halt, error}
      end
    end)
    |> case do
      {:ok, results, env} -> {:ok, Enum.reverse(results), env}
      {:error, _} = error -> error
    end
  end
end
