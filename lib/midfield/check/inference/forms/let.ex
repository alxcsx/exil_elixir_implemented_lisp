defmodule Midfield.Check.Inference.Forms.Let do
  @moduledoc """
  **Os vínculos são sequenciais?** Sim. Cada valor é checado antes de inserir seu próprio nome, e os seguintes podem consultá-lo.

  **Como trata `type-case`?** Usa os padrões anotados pela macro para restringir a variável inferida do sujeito.
  """

  import Midfield.Diagnostics.Diagnostic, only: [error: 2]

  alias Core.AST.{Identifier, List, Tuple}
  alias Core.{Env, Infer, Type}
  alias Midfield.Check.Annotations.TypeParser
  alias Midfield.Check.Inference.Bindings.Binding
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
      bound_names = Enum.map(pairs, &hd/1)

      case find_duplicate_bindings(bound_names) do
        {:duplicate, dup_node} ->
          error("declaração duplicada de #{dup_node.name}", dup_node.meta || meta)

        :ok ->
          with {:ok, rewritten_pairs, let_env} <- check_let_bindings(pairs, env, Env.new(env), []),
               :ok <- constrain_exhaustive_subject(let_env, meta),
               {:ok, rewritten_body, _} <- TypeChecker.check_sequence(body, let_env, :local) do
            flat_bindings = Enum.flat_map(rewritten_pairs, fn {k, v} -> [k, v] end)

            {:ok,
             %List{
               node
               | elements: [head, %Tuple{tup | elements: flat_bindings} | rewritten_body]
             }, env}
          end
      end
    end
  end

  defp check_let_bindings([], _eval_env, let_env, acc), do: {:ok, Enum.reverse(acc), let_env}

  defp check_let_bindings([[name_node, val_node] | rest], eval_env, let_env, acc) do
    case name_node do
      %Identifier{} = name ->
        with {:ok, rewritten_val, _} <- TypeChecker.check(val_node, let_env, :expression),
             {:ok, next_let_env} <-
               Binding.bind_name(name, let_env, Binding.binding_for(rewritten_val, let_env)) do
          check_let_bindings(rest, eval_env, next_let_env, [{name, rewritten_val} | acc])
        end

      _ ->
        error("let deve conter pares de identificador e valor", Map.get(name_node, :meta, %{}))
    end
  end

  defp find_duplicate_bindings(identifiers) do
    names =
      Enum.map(identifiers, fn
        %Identifier{name: n} -> n
        _ -> nil
      end)

    valid_names = Enum.reject(names, &is_nil/1)

    case valid_names -- Enum.uniq(valid_names) do
      [] -> :ok
      [dup | _] -> {:duplicate, Enum.find(identifiers, &(&1.name == dup))}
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
