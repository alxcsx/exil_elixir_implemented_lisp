defmodule Midfield.Checker.TypeForms do
  @moduledoc false

  import Midfield.Diagnostic, only: [error: 2]

  alias Core.AST
  alias Core.AST.{Identifier, List}
  alias Core.Env
  alias Core.Type
  alias Midfield.{Binding, Language, TypeChecker, TypeParser}

  @primitive_types Language.primitive_types()
  @type_operators Language.type_operators()

  def check_type_literal(%List{elements: [%Identifier{name: :_type}, type], meta: meta}, env) do
    with {:ok, parsed} <- TypeParser.parse_type(type, env) do
      {:ok, %AST.Literal{type: :Type, value: parsed, meta: meta}, env}
    end
  end

  def check_ffi(%List{elements: [%Identifier{name: name} | _]} = node, env) do
    case Binding.ffi_target(node) do
      {:ok, _module, _function, _arity} -> {:ok, node, env}
      :error -> Binding.invalid_ffi(Binding.public_ffi_name(name), node.meta)
    end
  end

  def check_subtype(
        %List{elements: [%Identifier{name: :"<:"}, type1, type2], meta: meta},
        env,
        scope
      ) do
    res1 = resolve_type_operand(type1, env, scope)
    res2 = resolve_type_operand(type2, env, scope)

    case {res1, res2} do
      {{:static, parsed1}, {:static, parsed2}} ->
        result = Type.subtype?(parsed1, parsed2)
        {:ok, %AST.Literal{type: :Key, value: result, meta: meta}, env}

      {{:error, _} = error, _} ->
        error

      {_, {:error, _} = error} ->
        error

      {operand1, operand2} ->
        {rewritten1, env1} = to_runtime_operand(operand1, meta, env)
        {rewritten2, env2} = to_runtime_operand(operand2, meta, env1)

        ffi_node = %List{
          elements: [
            %Identifier{name: :_unsafe_ffi, meta: meta},
            %AST.Literal{type: :Key, value: :"Elixir.Core.Type", meta: meta},
            %AST.Literal{type: :Key, value: :subtype?, meta: meta},
            %AST.Literal{type: :Int, value: 2, meta: meta}
          ],
          meta: meta
        }

        call_node = %List{
          elements: [ffi_node, rewritten1, rewritten2],
          meta: Map.put(meta, :result_type, {:Union, [{:Symbol, true}, {:Symbol, false}]})
        }

        {:ok, call_node, env2}
    end
  end

  def check_subtype(%List{elements: [%Identifier{name: :"<:"} | _], meta: meta}, _env, _scope) do
    error("<: espera exatamente 2 argumentos", meta)
  end

  def check_prev(
        %List{elements: [%Identifier{name: :"Type/prev"}, %Identifier{name: name}], meta: meta} =
          node,
        env
      ) do
    case Map.fetch(env.prev_bindings, {:var, name}) do
      {:ok, binding} ->
        instantiated = Binding.instantiate_binding(binding)
        {:ok, %{node | meta: Map.put(meta, :checked_binding, instantiated)}, env}

      :error ->
        error("sem definição anterior para #{name}", meta)
    end
  end

  def check_prev(%List{elements: [%Identifier{name: :"Type/prev"} | _], meta: meta}, _env) do
    error("Type/prev espera um identificador", meta)
  end

  defp resolve_type_operand(node, env, _scope) do
    case TypeParser.parse_type(node, env) do
      {:ok, parsed} ->
        {:static, parsed}

      {:error, reason} ->
        case node do
          %Identifier{name: name} ->
            if Env.has_var?(env, name) do
              case TypeChecker.check(node, env, :expression) do
                {:ok, rewritten, new_env} -> {:dynamic, rewritten, new_env}
                {:error, _} = error -> error
              end
            else
              {:error, reason}
            end

          %List{elements: [%Identifier{name: name} | _]}
          when name in @type_operators or name in @primitive_types ->
            {:error, reason}

          %List{elements: [%Identifier{name: name} | _]} ->
            if Env.has_type?(env, name) do
              {:error, reason}
            else
              case TypeChecker.check(node, env, :expression) do
                {:ok, rewritten, new_env} -> {:dynamic, rewritten, new_env}
                {:error, _} = error -> error
              end
            end

          _ ->
            case TypeChecker.check(node, env, :expression) do
              {:ok, rewritten, new_env} -> {:dynamic, rewritten, new_env}
              {:error, _} = error -> error
            end
        end
    end
  end

  defp to_runtime_operand({:static, parsed}, meta, env) do
    {%AST.Literal{type: :Type, value: parsed, meta: meta}, env}
  end

  defp to_runtime_operand({:dynamic, rewritten, new_env}, _meta, _env) do
    {rewritten, new_env}
  end
end
