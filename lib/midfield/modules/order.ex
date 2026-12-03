defmodule Midfield.Modules.Order do
  @moduledoc """
  **Quais dependências entram no grafo?** Imports por nome que apontam para membros do conjunto recebido.

  **O que acontece em um ciclo?** A travessia acusa a cadeia circular ao reencontrar um módulo ainda em processamento.
  """

  alias Core.AST.{Identifier, List, Module}

  @doc "Ordena por imports e acusa ciclos; imports de fora da lista são ignorados."
  def order(modules) do
    by_name = Map.new(modules, &{&1.name, &1})
    deps = Map.new(modules, &{&1.name, deps_of(&1, by_name)})

    case visit_all(Enum.map(modules, & &1.name), deps, %{}, []) do
      {:ok, ordered} -> {:ok, Enum.map(ordered, &Map.fetch!(by_name, &1))}
      {:error, _} = error -> error
    end
  end

  defp visit_all([], _deps, _states, acc), do: {:ok, acc}

  defp visit_all([name | rest], deps, states, acc) do
    with {:ok, states, emitted} <- visit(name, deps, states, [name]) do
      visit_all(rest, deps, states, acc ++ emitted)
    end
  end

  defp visit(name, deps, states, trail) do
    case states do
      %{^name => :done} ->
        {:ok, states, []}

      %{^name => :loading} ->
        cycle = trail |> Enum.reverse() |> Enum.drop_while(&(&1 != name))
        {:error, "dependência circular: #{Enum.join(cycle, " -> ")}"}

      _ ->
        states = Map.put(states, name, :loading)

        with {:ok, states, emitted} <- visit_deps(deps[name] || [], deps, states, trail) do
          {:ok, Map.put(states, name, :done), emitted ++ [name]}
        end
    end
  end

  defp visit_deps([], _deps, states, _trail), do: {:ok, states, []}

  defp visit_deps([dep | rest], deps, states, trail) do
    with {:ok, states, emitted} <- visit(dep, deps, states, [dep | trail]),
         {:ok, states, more} <- visit_deps(rest, deps, states, trail) do
      {:ok, states, emitted ++ more}
    end
  end

  defp deps_of(%Module{body: body}, by_name) do
    body
    |> Enum.flat_map(&imports_in/1)
    |> Enum.uniq()
    |> Enum.filter(&Map.has_key?(by_name, &1))
  end

  defp imports_in(%List{
         elements: [%Identifier{module: nil, name: :import}, %Identifier{} = target | _]
       }),
       do: [Identifier.module_name(target)]

  defp imports_in(_form), do: []
end
