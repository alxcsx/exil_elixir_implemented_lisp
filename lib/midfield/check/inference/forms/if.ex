defmodule Midfield.Check.Inference.Forms.If do
  @moduledoc """
  **Como recebe os ambientes dos ramos?** Usa o predicado já checado para obter vínculos estreitados quando aplicável.

  **O que registra?** O tipo resultante do condicional nos metadados da AST.
  """

  import Midfield.Diagnostics.Diagnostic, only: [error: 2]

  alias Core.AST.{Identifier, List}
  alias Midfield.Check.Inference.Bindings.Binding
  alias Midfield.Check.Inference.Calls.Narrowing
  alias Midfield.Check.TypeChecker

  def check(
        %List{
          elements: [%Identifier{module: nil, name: :if} = head, cond_expr, then_expr, else_expr]
        } = node,
        env
      ) do
    with {:ok, c, _} <- TypeChecker.check(cond_expr, env, :expression),
         {then_env, else_env} = Narrowing.branch_envs(c, env),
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

  def check(%List{elements: [%Identifier{module: nil, name: :if} | _], meta: meta}, _env),
    do: error("if espera exatamente 3 argumentos", meta)
end
