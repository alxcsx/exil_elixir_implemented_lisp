defmodule Midfield.Check.DefinitionReadiness do
  @moduledoc """
  **O que verifica?** As referências marcadas na AST e as dependências dos vínculos encontrados.

  **Quando um corpo pode citar uma definição futura?** Declarar uma função adia o uso do corpo. A disponibilidade é verificada onde a referência é exigida.
  """

  alias Core.{AST, Env}
  alias Core.AST.{Identifier, List, Tuple}

  def check_form(
        %List{
          elements: [
            %Identifier{module: nil, name: :def},
            _,
            %List{elements: [%Identifier{module: nil, name: :fn} | _]}
          ]
        },
        _env
      ),
      do: :ok

  def check_form(form, env), do: check([form], env)

  def check(forms, env) do
    references(forms)
    |> Enum.reduce_while({:ok, MapSet.new()}, fn {key, node}, {:ok, seen} ->
      case visit(key, env, seen) do
        {:ok, seen} ->
          {:cont, {:ok, seen}}

        {:missing, {_module, name}} ->
          line = Map.get(node.meta, :line, "?")

          {:halt,
           {:error,
            "#{node.name} depende de #{name}, que ainda não foi definido, na linha #{line}"}}
      end
    end)
    |> case do
      {:ok, _} -> :ok
      error -> error
    end
  end

  def dependencies(form) do
    [form]
    |> references()
    |> Enum.map(&elem(&1, 0))
    |> Enum.uniq()
  end

  defp visit(key, env, seen) do
    if MapSet.member?(seen, key) do
      {:ok, seen}
    else
      case Env.fetch_lookup(env, :defs, key) do
        {:ok, binding} ->
          dependencies = Map.get(binding, :definition_dependencies, [])

          Enum.reduce_while(dependencies, {:ok, MapSet.put(seen, key)}, fn dependency,
                                                                           {:ok, visited} ->
            case visit(dependency, env, visited) do
              {:ok, _} = result -> {:cont, result}
              missing -> {:halt, missing}
            end
          end)

        :error ->
          {:missing, key}
      end
    end
  end

  defp references(forms), do: Enum.flat_map(forms, &references_in/1)

  defp references_in(%Identifier{meta: %{forward_definition: key}} = node), do: [{key, node}]

  defp references_in(%Identifier{meta: %{checked_binding: %{definition_key: key}}} = node),
    do: [{key, node}]

  defp references_in(%List{elements: elements, meta: meta}),
    do: references(elements) ++ references(Map.get(meta, :overload_variants, []))

  defp references_in(%Tuple{elements: elements}), do: references(elements)

  defp references_in(%AST.Map{pairs: pairs}),
    do: Enum.flat_map(pairs, fn {key, value} -> references_in(key) ++ references_in(value) end)

  defp references_in(_), do: []
end
