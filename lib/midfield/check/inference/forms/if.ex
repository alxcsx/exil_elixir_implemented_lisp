defmodule Midfield.Check.Inference.Forms.If do
  @moduledoc """
  **Como recebe os ambientes dos ramos?** Usa o predicado já checado para obter vínculos estreitados quando aplicável.

  **O que registra?** O tipo resultante do condicional nos metadados da AST.
  """

  import Midfield.Diagnostics.Diagnostic, only: [error: 2]

  alias Core.AST.{Identifier, List}
  alias Core.Infer
  alias Midfield.Check.RuntimeSignature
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
         {:ok, t, then_type} <- check_branch(then_expr, then_env),
         {:ok, e, else_type} <- check_branch(else_expr, else_env) do
      result = Binding.list_element_type([then_type, else_type])

      {:ok,
       %List{node | elements: [head, c, t, e], meta: Map.put(node.meta, :result_type, result)},
       env}
    end
  end

  def check(%List{elements: [%Identifier{module: nil, name: :if} | _], meta: meta}, _env),
    do: error("if espera exatamente 3 argumentos", meta)

  defp check_branch(expr, {env, true}) do
    with {:ok, checked, _} <- TypeChecker.check(expr, env, :expression) do
      {:ok, checked, Binding.binding_for(checked, env).type}
    end
  end

  defp check_branch(expr, {env, false}) do
    # Verifica a forma e os nomes sem restringir as variáveis dos ramos alcançáveis.
    Infer.probe(fn ->
      with {:ok, checked, _} <- TypeChecker.check(expr, env, :expression) do
        {:ok, RuntimeSignature.runtime_signature(checked), :Never}
      end
    end)
  end
end
