defmodule Midfield.Macros.MacroExpander do
  @moduledoc """
  **Como trata um módulo?** Percorre as formas em ordem, prepara declarações e confere os corpos das macros.

  **O que retorna?** AST expandida e ambiente, ou o erro que parou a expansão.
  """

  alias Core.{AST, Env, RuntimeEnv}
  alias Core.AST.{Identifier, List}
  alias Core.RuntimeEnv.DeferredDefinition
  alias Midfield.Check.{DefinitionReadiness, TypeChecker}
  alias Midfield.Check.Declarations.ForwardSignatures
  alias Midfield.Constants.Limits
  alias Midfield.Desugar.Desugar
  alias Midfield.Macros.{Expander, Quote}

  @max_expansion_depth Limits.max_expansion_depth()
  @macro_env_key {__MODULE__, :macro_env}

  def current_env, do: Process.get(@macro_env_key)

  defp with_macro_env(env, fun) do
    previous = Process.put(@macro_env_key, env)

    try do
      fun.()
    after
      if previous == nil,
        do: Process.delete(@macro_env_key),
        else: Process.put(@macro_env_key, previous)
    end
  end

  def run(%AST.Module{body: trees} = root, env) do
    try do
      forward_env = ForwardSignatures.collect_forward_signatures(trees, env)

      {expanded_trees, expansion_env} =
        Backend.Runtime.with_expansion_cache(fn ->
          Enum.flat_map_reduce(trees, forward_env, &expand_module_form/2)
        end)

      final_env = %{
        expansion_env
        | types: env.types,
          defs: env.defs,
          forward_signatures: env.forward_signatures,
          runtime_env: env.runtime_env
      }

      {:ok, %AST.Module{root | body: expanded_trees}, final_env}
    rescue
      e in RuntimeError -> {:error, e.message}
    end
  end

  def run(ast, env) do
    try do
      {expanded, final_env} = Expander.expand(ast, env)
      {:ok, expanded, final_env}
    rescue
      e in RuntimeError -> {:error, e.message}
    end
  end

  @doc false
  def inspect_module(%AST.Module{} = module, env, mode) do
    initial = ForwardSignatures.collect_forward_signatures(module.body, env)

    try do
      {forms, prepared_env} =
        Backend.Runtime.with_expansion_cache(fn ->
          Enum.flat_map_reduce(module.body, initial, fn form, current ->
            case mode do
              :once -> inspect_step(form, current)
              :full -> expand_module_form(form, current, :inspection)
              :typed -> expand_module_form(form, current)
            end
          end)
        end)

      expanded = %{module | body: forms}

      case mode do
        :typed ->
          checker_env = %{prepared_env | types: env.types, defs: env.defs}

          with {:ok, desugared} <- Desugar.run(expanded),
               {:ok, checked, checked_env} <- TypeChecker.run(desugared, checker_env) do
            {:ok, checked, %{checked_env | forward_signatures: env.forward_signatures}}
          end

        _ ->
          {:ok, expanded, %{prepared_env | forward_signatures: env.forward_signatures}}
      end
    rescue
      error in RuntimeError -> {:error, error.message}
    end
  end

  defp inspect_step(form, env) do
    once = Expander.macroexpand_1(form, env)

    case once do
      %AST.Module{name: nil, body: forms} ->
        Enum.flat_map_reduce(forms, env, &prepare_inspected_form/2)

      _ ->
        prepare_inspected_form(once, env)
    end
  end

  defp prepare_inspected_form(form, env) do
    case form do
      %List{elements: [%Identifier{module: nil, name: name} | _]}
      when name in [:"def-macro", :import] ->
        expand_module_form(form, env, :inspection)

      %List{elements: [%Identifier{module: nil, name: name} | _]}
      when name in [:def, :spec, :"def-type"] ->
        {prepared, next_env} = prepare_expanded_form(form, env, :inspection)
        {Elixir.List.wrap(prepared), next_env}

      _ ->
        {Elixir.List.wrap(form), env}
    end
  end

  # As macros veem as declarações anteriores no mesmo ambiente de tipos.
  # Um def só é avaliado durante a expansão se o corpo da macro o consultar.

  defp expand_module_form(form, env, mode \\ :check, depth \\ 0) do
    {expanded, next_env} = Expander.expand(form, env)
    next_env = check_new_macros(env, next_env)

    case expanded do
      %AST.Module{name: nil, meta: meta} when depth >= @max_expansion_depth ->
        raise "limite de expansão de macro excedido na linha #{Quote.line_of(meta)} (possível recursão infinita)"

      %AST.Module{name: nil, body: forms} ->
        Enum.flat_map_reduce(forms, next_env, &expand_module_form(&1, &2, mode, depth + 1))

      _ ->
        {prepared, next_env} = prepare_expanded_form(expanded, next_env, mode)
        {Elixir.List.wrap(prepared), next_env}
    end
  end

  defp prepare_expanded_form(expanded, next_env, mode) do
    with {:ok, desugared} <- Desugar.run(expanded),
         {:ok, declaration, checked_env} <-
           ForwardSignatures.prepare_declaration(desugared, next_env) do
      {expanded, defer_definition(declaration, checked_env)}
    else
      {:error, _message} when mode == :inspection -> {expanded, next_env}
      {:error, message} -> raise message
    end
  end

  defp defer_definition(
         %List{
           elements: [
             %Identifier{module: nil, name: :def},
             %Identifier{module: nil, name: name},
             _
           ]
         } = form,
         env
       ) do
    runtime = RuntimeEnv.from_compile_env(env)
    deferred = %DeferredDefinition{id: make_ref(), form: form, env: runtime}
    %{env | runtime_env: RuntimeEnv.put_def(runtime, name, deferred)}
  end

  defp defer_definition(_form, env), do: env

  defp check_new_macros(previous, env) do
    macros =
      Map.new(env.macros, fn {key, macro} ->
        if Map.get(previous.macros, key) == macro do
          {key, macro}
        else
          {key, Map.put(macro, :checked_body, check_macro_body!(macro, previous))}
        end
      end)

    %{env | macros: macros}
  end

  defp check_macro_body!(macro, env) do
    forms = Enum.map(macro.body, &Quote.expand_macro_body(&1, env))
    {expanded, _} = Expander.expand_list(forms, env)
    parameters = macro.args ++ if(macro.rest, do: [macro.rest], else: [])

    with {:ok, desugared} <- Desugar.run(expanded),
         {:ok, checked} <- TypeChecker.check_macro_body(desugared, parameters, env) do
      checked
    else
      {:error, message} -> raise message <> " (no corpo de #{macro.name})"
    end
  end

  def apply_macro(head, call_args, parent_env) do
    macro_name = Identifier.text(head)
    macro_node = Env.get_macro(parent_env, head)

    if is_nil(macro_node) do
      raise "macro desconhecida: #{macro_name}"
    end

    fixed_count = length(macro_node.args)

    if (is_nil(macro_node.rest) and fixed_count != length(call_args)) or
         (not is_nil(macro_node.rest) and fixed_count > length(call_args)) do
      expectation = if macro_node.rest, do: "ao menos #{fixed_count}", else: fixed_count
      raise "macro #{macro_name} espera #{expectation} argumento(s), recebeu #{length(call_args)}"
    end

    bindings =
      macro_node.args
      |> Enum.map(& &1.name)
      |> Enum.zip(call_args)
      |> Map.new()

    bindings =
      if macro_node.rest do
        Map.put(bindings, macro_node.rest.name, %List{
          elements: Enum.drop(call_args, fixed_count)
        })
      else
        bindings
      end

    child_env =
      Core.RuntimeEnv.from_compile_env(parent_env)
      |> Map.merge(Map.get(macro_node, :scope, %{}))
      |> Core.RuntimeEnv.put_vars(bindings)

    compiled_body =
      Map.get_lazy(macro_node, :checked_body, fn -> check_macro_body!(macro_node, parent_env) end)

    case DefinitionReadiness.check(compiled_body, parent_env) do
      :ok -> :ok
      {:error, message} -> raise message
    end

    {result, _} =
      with_macro_env(parent_env, fn -> Backend.Compiler.eval(compiled_body, child_env) end)

    Core.AST.to_ast(result)
  end
end
