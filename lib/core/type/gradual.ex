defmodule Core.Type.Gradual do
  @moduledoc false

  alias Core.Type
  alias Core.Type.Subtype

  @doc "Relação gradual simétrica e não transitiva, independente da subtipagem."
  def consistent?(left, right), do: assignable?(left, right) or assignable?(right, left)

  @doc false
  def assignable?(actual, expected), do: assignable?(actual, expected, MapSet.new())

  defp assignable?(:Dynamic, _, _seen), do: true
  defp assignable?(_, :Dynamic, _seen), do: true
  defp assignable?(t, t, _seen), do: true

  defp assignable?({:Union, members}, target, seen),
    do: Enum.all?(members, &assignable?(&1, target, seen))

  defp assignable?({:Rec, _, _} = actual, {:Rec, _, _} = expected, seen) do
    if MapSet.member?(seen, {actual, expected}) do
      true
    else
      assignable?(
        Type.unfold(actual),
        Type.unfold(expected),
        MapSet.put(seen, {actual, expected})
      )
    end
  end

  defp assignable?({:Rec, _, _} = actual, expected, seen) do
    if MapSet.member?(seen, {actual, expected}) do
      true
    else
      assignable?(Type.unfold(actual), expected, MapSet.put(seen, {actual, expected}))
    end
  end

  defp assignable?(actual, {:Rec, _, _} = expected, seen) do
    if MapSet.member?(seen, {actual, expected}) do
      true
    else
      assignable?(actual, Type.unfold(expected), MapSet.put(seen, {actual, expected}))
    end
  end

  defp assignable?(source, {:Union, members}, seen),
    do: Enum.any?(members, &assignable?(source, &1, seen))

  defp assignable?(source, {:Intersection, members}, seen),
    do: Enum.all?(members, &assignable?(source, &1, seen))

  defp assignable?({:Intersection, members} = source, target, seen),
    do:
      Subtype.subtype?(source, target, seen) or Enum.any?(members, &assignable?(&1, target, seen))

  defp assignable?({:List, a}, {:List, b}, seen), do: assignable?(a, b, seen)

  defp assignable?({:Tuple, a}, {:Tuple, b}, seen) when length(a) == length(b),
    do: Enum.all?(Enum.zip(a, b), fn {x, y} -> assignable?(x, y, seen) end)

  defp assignable?({:Map, fields}, {:Map, expected}, seen) do
    Enum.all?(expected, fn {key, type} ->
      case Map.fetch(fields, key) do
        {:ok, actual} -> assignable?(actual, type, seen)
        :error -> false
      end
    end)
  end

  defp assignable?({:Fn, a, r}, {:Fn, b, s}, seen) when length(a) == length(b),
    do: assignable?({:Tuple, b}, {:Tuple, a}, seen) and assignable?(r, s, seen)

  defp assignable?(actual, expected, seen), do: Subtype.subtype?(actual, expected, seen)

  @doc false
  def gradual?(:Dynamic), do: true
  def gradual?(type), do: Type.any_child?(type, &gradual?/1)
end
