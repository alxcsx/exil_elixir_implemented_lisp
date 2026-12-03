defmodule Midfield.Checker.Conditional do
  @moduledoc false

  import Midfield.Diagnostic, only: [error: 2]

  alias Core.AST.{Identifier, List}
  alias Core.Env
  alias Core.Infer
  alias Core.Type
  alias Midfield.{Binding, TypeChecker}

  def check(
        %List{elements: [%Identifier{name: :if} = head, cond_expr, then_expr, else_expr]} = node,
        env
      ) do
    with {:ok, c, _} <- TypeChecker.check(cond_expr, env, :expression),
         {then_env, else_env} = branch_envs(c, env),
         {:ok, t, _} <- TypeChecker.check(then_expr, then_env, :expression),
         {:ok, e, _} <- TypeChecker.check(else_expr, else_env, :expression) do
      result =
        Binding.list_element_type([
          Binding.binding_for(t, then_env).type,
          Binding.binding_for(e, else_env).type
        ])

      {:ok,
       %List{node | elements: [head, c, t, e], meta: Map.put(node.meta, :result_type, result)},
       env}
    end
  end

  def check(%List{elements: [%Identifier{name: :if} | _], meta: meta}, _env),
    do: error("if espera exatamente 3 argumentos", meta)

  def branch_envs(%List{meta: %{narrows: {name, pattern}}}, env) do
    binding = Binding.binding_for(%Identifier{name: name}, env)
    domain = Infer.coalesce(binding.type, :negative)
    then_type = Type.refine(domain, pattern)
    remaining = Type.subtract(domain, pattern)
    else_type = if remaining == domain, do: binding.type, else: remaining

    {Env.new(env)
     |> Env.put_var(name, %{type: then_type, arity: Binding.arity_for_type(then_type)}),
     Env.new(env)
     |> Env.put_var(name, %{type: else_type, arity: Binding.arity_for_type(else_type)})}
  end

  def branch_envs(_, env), do: {Env.new(env), Env.new(env)}

  def continuation_env(
        %List{elements: [%Identifier{name: :if}, condition, yes, no]},
        env
      ) do
    {yes_env, no_env} = branch_envs(condition, env)

    case condition do
      %List{meta: %{narrows: {name, _}}} ->
        cond do
          Binding.binding_for(no, no_env).type == :Never ->
            Env.put_var(env, name, Env.get_var(yes_env, name))

          Binding.binding_for(yes, yes_env).type == :Never ->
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
