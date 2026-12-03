defmodule Midfield.Check.Inference.Forms.Let do
  @moduledoc """
  **Como entram os vínculos?** Cada valor é checado antes de vincular seu identificador ou padrão. As expressões seguintes podem consultar esses nomes.

  **Como trata `type-case`?** Usa os padrões anotados pela macro para restringir a variável inferida do sujeito.
  """

  import Midfield.Diagnostics.Diagnostic, only: [error: 2]

  alias Core.AST.{Identifier, List, Tuple}
  alias Core.{Env, Infer, Type}
  alias Midfield.Check.Annotations.TypeParser
  alias Midfield.Check.Inference.Bindings.{Binding, LetPattern}
  alias Midfield.Check.Inference.Calls.Narrowing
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
           :ok <- constrain_exhaustive_subject(let_env, meta),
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

  defp constrain_exhaustive_subject(env, %{exhaustive_patterns: {name, patterns}} = meta) do
    case Env.get_var(env, name) do
      %{type: {:infer, _} = variable} when patterns != [] ->
        with {:ok, types} <- TypeParser.parse_types(patterns, env),
             {:ok, tests} <- Narrowing.testable_patterns(types, meta) do
          upper = Type.union(tests)

          case Infer.constrain(variable, upper) do
            :ok ->
              :ok

            {:error, {actual, expected}} ->
              error(
                "type-case: tipo #{Type.format(actual)} incompatível com #{Type.format(expected)}",
                meta
              )
          end
        end

      _ ->
        :ok
    end
  end

  defp constrain_exhaustive_subject(_, _), do: :ok
end
