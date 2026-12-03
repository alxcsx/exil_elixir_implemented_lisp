defmodule Core.Type.Narrow do
  @moduledoc false

  alias Core.Type
  alias Core.Type.Subtype

  @doc "Converte um tipo testável no tipo observado em execução."
  def testable(type), do: testable(type, MapSet.new())

  defp testable(type, _seen) when type in [:Int, :Float, :Str, :Symbol, :List, :Tuple, :Map],
    do: {:ok, type}

  defp testable({:Symbol, _} = type, _seen), do: {:ok, type}

  defp testable({:Fn, args, _}, _seen),
    do: {:ok, {:Fn, Elixir.List.duplicate(:Never, length(args)), :Unknown}}

  defp testable({:List, element}, seen) do
    with {:ok, type} <- testable(element, seen), do: {:ok, {:List, type}}
  end

  defp testable({:Tuple, elements}, seen) do
    with {:ok, types} <- testable_many(elements, seen), do: {:ok, {:Tuple, types}}
  end

  defp testable({:Map, fields}, seen) do
    with {:ok, types} <- testable_many(Map.values(fields), seen) do
      {:ok, {:Map, Map.new(Enum.zip(Map.keys(fields), types))}}
    end
  end

  defp testable({:Union, members}, seen) do
    with {:ok, types} <- testable_many(members, seen), do: {:ok, Type.union(types)}
  end

  defp testable({:Rec, key, body}, seen) do
    if MapSet.member?(seen, key) do
      {:ok, {:Self, key}}
    else
      with {:ok, checked} <- testable(body, MapSet.put(seen, key)),
           do: {:ok, {:Rec, key, checked}}
    end
  end

  defp testable({:Self, key} = self, seen) do
    if MapSet.member?(seen, key), do: {:ok, self}, else: :error
  end

  defp testable(_, _seen), do: :error

  defp testable_many(types, seen) do
    Enum.reduce_while(types, {:ok, []}, fn type, {:ok, acc} ->
      case testable(type, seen) do
        {:ok, checked} -> {:cont, {:ok, [checked | acc]}}
        :error -> {:halt, :error}
      end
    end)
    |> case do
      {:ok, reversed} -> {:ok, Enum.reverse(reversed)}
      :error -> :error
    end
  end

  @doc "Interseção conservadora com distribuição sobre uniões."
  def refine(type, pattern), do: refine(type, pattern, MapSet.new())

  defp refine(:Never, _, _seen), do: :Never
  defp refine(_, :Never, _seen), do: :Never
  defp refine(type, type, _seen), do: type

  defp refine(:Dynamic, {:Fn, _, _} = arity_check, _seen),
    do: {:Intersection, [:Dynamic, arity_check]}

  defp refine(:Dynamic, {:Rec, _, _} = pattern, _seen), do: pattern

  defp refine(:Dynamic, {:Union, patterns}, seen),
    do: Type.union(Enum.map(patterns, &refine(:Dynamic, &1, seen)))

  defp refine(:Dynamic, pattern, _seen), do: refine_dynamic_members(pattern)
  defp refine({:infer, _}, pattern, _seen), do: pattern

  defp refine({:Union, members}, pattern, seen),
    do: Type.union(Enum.map(members, &refine(&1, pattern, seen)))

  defp refine(type, {:Union, patterns}, seen),
    do: Type.union(Enum.map(patterns, &refine(type, &1, seen)))

  defp refine({:Intersection, members}, pattern, seen) do
    Enum.reduce(members, pattern, fn type, acc -> refine(type, acc, seen) end)
  end

  defp refine({:Rec, _, _} = type, pattern, seen) do
    if MapSet.member?(seen, {type, pattern}) do
      if Subtype.overlap?(type, pattern), do: Type.meet(type, pattern), else: :Never
    else
      refine(Type.unfold(type), pattern, MapSet.put(seen, {type, pattern}))
    end
  end

  defp refine(type, {:Rec, _, _} = pattern, seen) do
    if MapSet.member?(seen, {type, pattern}) do
      if Subtype.overlap?(type, pattern), do: Type.meet(type, pattern), else: :Never
    else
      refine(type, Type.unfold(pattern), MapSet.put(seen, {type, pattern}))
    end
  end

  defp refine({:List, element}, {:List, expected}, seen),
    do: {:List, refine(element, expected, seen)}

  defp refine({:Tuple, elements}, {:Tuple, expected}, seen)
       when length(elements) == length(expected) do
    members = Enum.zip_with(elements, expected, &refine(&1, &2, seen))
    if :Never in members, do: :Never, else: {:Tuple, members}
  end

  defp refine({:Map, fields}, {:Map, expected}, seen) do
    members = Map.merge(fields, expected, fn _key, type, check -> refine(type, check, seen) end)
    if :Never in Map.values(members), do: :Never, else: {:Map, members}
  end

  # A representação estática não distingue aqui funções variádicas.
  defp refine({:Fn, _, _} = type, {:Fn, _, _}, _seen), do: type

  defp refine(type, pattern, _seen) do
    if Subtype.overlap?(type, pattern), do: Type.meet(type, pattern), else: :Never
  end

  defp refine_dynamic_members({:List, element}), do: {:List, refine(:Dynamic, element)}

  defp refine_dynamic_members({:Map, fields}),
    do: {:Map, Map.new(fields, fn {key, type} -> {key, refine(:Dynamic, type)} end)}

  defp refine_dynamic_members({:Tuple, elements}),
    do: {:Tuple, Enum.map(elements, &refine(:Dynamic, &1))}

  defp refine_dynamic_members(type), do: type

  @doc "Remove alternativas inteiramente cobertas, conservando aproximações parciais."
  def subtract(:Unknown, _pattern), do: :Unknown
  def subtract(:Dynamic, _pattern), do: :Dynamic
  def subtract(type, type), do: :Never

  def subtract({:Fn, args, _} = type, {:Fn, expected, _}),
    do: if(length(args) == length(expected), do: :Never, else: type)

  def subtract({:Rec, _, _} = type, pattern) do
    unfolded = Type.unfold(type)
    remaining = subtract(unfolded, pattern)
    if remaining == unfolded, do: type, else: remaining
  end

  def subtract({:Union, members}, pattern),
    do: Type.union(Enum.map(members, &subtract(&1, pattern)))

  def subtract(type, pattern), do: if(Subtype.subtype?(type, pattern), do: :Never, else: type)
end
