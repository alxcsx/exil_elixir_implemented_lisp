defmodule Midfield.Checker.Module do
  @moduledoc false

  import Midfield.Diagnostic, only: [error: 2]

  alias Core.AST.{Identifier, List}
  alias Core.Env
  alias Core.Infer
  alias Midfield.{Binding, DeclarationChecker, DefinitionReadiness, Language, TypeParser}

  @reserved_names Language.reserved_names()

  def check_def_type(
        %List{elements: [%Identifier{name: :"def-type"}, %Identifier{} = name, type]},
        env
      ) do
    with :ok <- TypeParser.check_type_name(name, env) do
      prev_type = Env.get_type(env, name.name)
      key = {name.name, System.unique_integer([:positive, :monotonic])}
      type_env = Env.put_type(env, name.name, {:self_type, name.name, key, []})

      type_env =
        if prev_type,
          do: %{
            type_env
            | prev_bindings: Map.put(type_env.prev_bindings, {:type, name.name}, prev_type)
          },
          else: type_env

      with {:ok, parsed_type} <- TypeParser.parse_type_definition(type, type_env) do
        {:ok, nil, Env.put_type(env, name.name, parsed_type)}
      end
    end
  end

  def check_def(
        %List{elements: [%Identifier{name: :def} = head, %Identifier{} = name, value]} = node,
        env,
        :module
      ) do
    cond do
      name.name == :Any ->
        TypeParser.removed_any(name.meta)

      name.name in @reserved_names ->
        error("identificador reservado #{name.name}", name.meta)

      Env.has_type?(env, name.name) ->
        error("nome de variável coincide com tipo: #{name.name}", name.meta)

      true ->
        signature = Env.get_module_type(env, {:spec, name.name})
        prev_binding = Env.get_var(env, name.name)

        binding =
          Binding.binding_for(value, env)
          |> Binding.binding_with_signature(signature)
          |> Binding.annotate_ffi_binding(value)

        recursive_type =
          if is_nil(signature) and match?(%List{elements: [%Identifier{name: :fn} | _]}, value),
            do: Infer.fresh(),
            else: nil

        value_env =
          def_value_env(env, name.name, binding, signature, recursive_type, prev_binding)

        with {:ok, rewritten_value, _} <-
               DeclarationChecker.check_definition_value(
                 value,
                 value_env,
                 signature,
                 name.name,
                 name.meta
               ),
             :ok <-
               Binding.constrain_definition(recursive_type, rewritten_value, value_env, name.meta) do
          {final_binding, checked_meta} =
            finalize_def_binding(node, env, name.name, binding, signature, rewritten_value)

          next_env =
            env
            |> Env.delete_type({:spec, name.name})
            |> Env.put_def(name.name, final_binding)

          {:ok, %List{node | elements: [head, name, rewritten_value], meta: checked_meta},
           next_env}
        end
    end
  end

  def check_def(node, _env, _scope),
    do: error("declaração def fora do módulo ou inválida", node.meta)

  defp def_value_env(env, name, binding, signature, recursive_type, prev_binding) do
    value_env =
      cond do
        recursive_type ->
          Env.new(env) |> Env.put_def(name, %{type: recursive_type, arity: :unknown})

        not is_nil(signature) ->
          Env.new(env) |> Env.put_def(name, binding)

        true ->
          %{Env.new(env) | defining: name}
      end

    if prev_binding,
      do: %{
        value_env
        | prev_bindings: Map.put(value_env.prev_bindings, {:var, name}, prev_binding)
      },
      else: value_env
  end

  defp finalize_def_binding(node, env, name, binding, signature, rewritten_value) do
    final_binding =
      if is_nil(signature) do
        inferred = Binding.binding_for(rewritten_value, env)
        scheme = Infer.generalize(inferred.type)

        display_type =
          if match?({:Fn, _, _}, inferred.type),
            do: inferred.type,
            else: Infer.coalesce(inferred.type)

        inferred |> Map.put(:type, display_type) |> Map.put(:scheme, scheme)
      else
        binding
      end

    final_binding =
      final_binding
      |> Map.put(:definition_key, {env.current_module, name})
      |> Map.put(:definition_dependencies, DefinitionReadiness.dependencies(rewritten_value))

    checked_meta =
      case Binding.function_signature(final_binding) do
        %{args: _, result: _} = function_type ->
          Map.put(node.meta, :function_signature, function_type)

        _ ->
          node.meta
      end

    {final_binding, Map.put(checked_meta, :declared_signature, signature)}
  end
end
