defmodule Midfield.Check.Inference.Forms.Let do
  @moduledoc """
  Checa blocos `let`, seus valores e padrões locais em escopo aninhado.
  Recebe nó `let` e ambiente; devolve nó anotado com o tipo da última expressão.
  """

  import Midfield.Diagnostics.Diagnostic, only: [error: 2]

  alias Core.AST.{Identifier, List, Tuple}
  alias Core.Env
  alias Midfield.Check.Inference.Bindings.{Binding, LetPattern}
  alias Midfield.Check.TypeChecker

  def check(
        %List{
          elements: [
            %Identifier{module: nil, name: :let} = head,
            %Tuple{elements: []} = tup | body
          ]
        } =
          node,
        env
      ) do
    with {:ok, rewritten_body, _} <- TypeChecker.check_sequence(body, Env.new(env), :local) do
      {:ok, %List{node | elements: [head, tup | rewritten_body]}, env}
    end
  end

  def check(
        %List{
          elements: [
            %Identifier{module: nil, name: :let} = head,
            %Tuple{elements: bindings} = tup | body
          ],
          meta: meta
        } = node,
        env
      ) do
    if rem(length(bindings), 2) != 0 do
      error("let deve conter pares de identificador e valor", meta)
    else
      pairs = Enum.chunk_every(bindings, 2)

      with {:ok, rewritten_pairs, let_env} <- check_let_bindings(pairs, Env.new(env), []),
           {:ok, rewritten_body, _} <- TypeChecker.check_sequence(body, let_env, :local) do
        flat_bindings = Enum.flat_map(rewritten_pairs, fn {key, value} -> [key, value] end)

        {:ok,
         %List{
           node
           | elements: [head, %Tuple{tup | elements: flat_bindings} | rewritten_body]
         }, env}
      end
    end
  end

  defp check_let_bindings([], env, acc), do: {:ok, Enum.reverse(acc), env}

  defp check_let_bindings([[pattern, value] | rest], env, acc) do
    with {:ok, rewritten, _} <- TypeChecker.check(value, env, :expression),
         {:ok, scoped} <- LetPattern.bind(pattern, Binding.binding_for(rewritten, env), env) do
      check_let_bindings(rest, scoped, [{pattern, rewritten} | acc])
    end
  end
end
