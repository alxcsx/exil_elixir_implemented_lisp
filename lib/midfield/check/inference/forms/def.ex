defmodule Midfield.Check.Inference.Forms.Def do
  @moduledoc """
  **Como trata uma função recursiva inferida?** Prepara uma variável de inferência para a referência ao próprio nome e restringe o tipo após a checagem.

  **O que fica no ambiente?** O vínculo final, com assinatura ou esquema quando aplicável e as dependências da definição.
  """

  import Midfield.Diagnostics.Diagnostic, only: [error: 2]

  alias Core.AST.{Identifier, List}
  alias Core.{Env, Infer}
  alias Midfield.Check.Declarations.Definition, as: DeclarationChecker
  alias Midfield.Check.DefinitionReadiness
  alias Midfield.Check.Inference.Bindings.{Binding, Ffi}
  alias Midfield.Constants.Language

  def check_def(
        %List{
          elements: [
            %Identifier{module: nil, name: :def} = head,
            %Identifier{module: nil} = name,
            value
          ]
        } = node,
        env,
        :module
      ) do
    cond do
      name.name in Language.reserved_names() ->
        error("identificador reservado #{name.name}", name.meta)

      Env.has_type?(env, name.name) ->
        error("nome de variável coincide com tipo: #{name.name}", name.meta)

      true ->
        signature = Env.get_module_type(env, {:spec, name.name})
        prev_binding = Env.get_var(env, name.name)

        binding =
          Binding.binding_for(value, env)
          |> Binding.binding_with_signature(signature)
          |> Ffi.annotate_ffi_binding(value)

        recursive_type =
          if is_nil(signature) and
               match?(%List{elements: [%Identifier{module: nil, name: :fn} | _]}, value),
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

    {final_binding, checked_meta}
  end
end
