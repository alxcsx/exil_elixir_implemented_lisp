defmodule Midfield.Check.Inference.Calls.Narrowing do
  @moduledoc """
  **De onde vêm os padrões?** De descritores testáveis associados às assinaturas com `Narrows`.

  **Como propaga a informação?** Refina no ramo verdadeiro, subtrai no falso e considera ramos `Never` na continuação.
  """

  import Midfield.Diagnostics.Diagnostic, only: [error: 2]

  alias Core.{AST, Env, Infer, Type}
  alias Core.AST.{Identifier, List}
  alias Midfield.Check.Inference.Bindings.Binding

  def apply_type_predicate(node, args, %{predicate: {value_index, type_index}}) do
    case Enum.at(args, type_index) do
      %AST.Literal{type: :Type, value: type} = literal ->
        with {:ok, pattern} <- testable_type(type, node.meta) do
          node =
            case Enum.at(args, value_index) do
              %Identifier{} = identifier ->
                %{node | meta: Map.put(node.meta, :narrows, {%{identifier | meta: %{}}, pattern})}

              _ ->
                node
            end

          {:ok, node, Elixir.List.replace_at(args, type_index, %{literal | value: pattern})}
        end

      _ ->
        error("predicado de tipo espera um descritor de tipo", node.meta)
    end
  end

  def apply_type_predicate(node, args, _signature), do: {:ok, node, args}

  def testable_type(type, meta) do
    case Type.testable(type) do
      {:ok, pattern} -> {:ok, pattern}
      :error -> error("tipo não testável: #{Type.format(type)}", meta)
    end
  end

  def testable_patterns(types, meta) do
    Enum.reduce_while(types, {:ok, []}, fn type, {:ok, acc} ->
      case testable_type(type, meta) do
        {:ok, test} -> {:cont, {:ok, [test | acc]}}
        error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, tests} -> {:ok, Enum.reverse(tests)}
      error -> error
    end
  end

  def branch_envs(%List{meta: %{narrows: {name, pattern}}}, env) do
    binding = Binding.binding_for(name, env)
    domain = Infer.coalesce(binding.type, :negative)
    then_type = Type.refine(domain, pattern)
    remaining = Type.subtract(domain, pattern)
    else_type = if remaining == domain, do: binding.type, else: remaining

    {branch(env, name, then_type), branch(env, name, else_type)}
  end

  def branch_envs(_, env), do: {{Env.new(env), true}, {Env.new(env), true}}

  defp branch(env, name, type) do
    scoped = Env.put_var(Env.new(env), name, %{type: type, arity: Binding.arity_for_type(type)})
    {scoped, type != :Never}
  end

  def continuation_env(
        %List{elements: [%Identifier{module: nil, name: :if}, condition, yes, no]},
        env
      ) do
    {{yes_env, yes_reachable?}, {no_env, no_reachable?}} = branch_envs(condition, env)

    case condition do
      %List{meta: %{narrows: {name, _}}} ->
        cond do
          not no_reachable? or Binding.binding_for(no, no_env).type == :Never ->
            Env.put_var(env, name, Env.get_var(yes_env, name))

          not yes_reachable? or Binding.binding_for(yes, yes_env).type == :Never ->
            Env.put_var(env, name, Env.get_var(no_env, name))

          true ->
            env
        end

      _ ->
        env
    end
  end

  def continuation_env(_, env), do: env
end
