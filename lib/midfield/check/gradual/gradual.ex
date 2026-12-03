defmodule Midfield.Check.Gradual.Gradual do
  @moduledoc false

  alias Core.{Infer, Type}
  alias Midfield.Check.Gradual.RuntimeCast

  def gradual?(type) do
    Type.gradual?(type) or Type.gradual?(Infer.coalesce(type)) or
      Type.gradual?(Infer.coalesce(type, :negative))
  end

  def constrain(actual, expected) do
    if gradual?(actual) or gradual?(expected) do
      assign(actual, expected, MapSet.new())
    else
      Infer.constrain(actual, expected)
    end
  end

  defp assign(type, type, _seen), do: :ok

  defp assign({:type_var, _} = actual, expected, _seen), do: Infer.constrain(actual, expected)

  defp assign(_, :Dynamic, _seen), do: :ok

  defp assign(:Dynamic, expected, seen), do: assign_dynamic(expected, seen)

  defp assign({:infer, _} = actual, expected, seen) do
    resolved = Infer.coalesce(actual)

    if Type.gradual?(resolved),
      do: assign(resolved, expected, seen),
      else: Infer.constrain(actual, expected)
  end

  defp assign(actual, {:infer, _} = expected, seen) do
    case Infer.coalesce(expected, :negative) do
      ^expected ->
        Infer.constrain(actual, expected)

      target ->
        with :ok <- assign(actual, target, seen) do
          # Use os limites estáticos no grafo. A expressão original recebe o cast.
          Infer.constrain(target, expected)
        end
    end
  end

  defp assign({:Rec, _, _} = actual, expected, seen) do
    if MapSet.member?(seen, {actual, expected}) do
      :ok
    else
      assign(Type.unfold(actual), expected, MapSet.put(seen, {actual, expected}))
    end
  end

  defp assign(actual, {:Rec, _, _} = expected, seen) do
    if contains_fn?(expected) and gradual?(actual) do
      {:error, {actual, expected}}
    else
      if MapSet.member?(seen, {actual, expected}) do
        :ok
      else
        assign(actual, Type.unfold(expected), MapSet.put(seen, {actual, expected}))
      end
    end
  end

  defp assign({:Union, members}, expected, seen),
    do: each(members, &assign(&1, expected, seen))

  defp assign(actual, {:Union, members} = expected, seen),
    do: choose(members, &assign(actual, &1, seen), {actual, expected})

  defp assign(actual, {:Intersection, members}, seen),
    do: each(members, &assign(actual, &1, seen))

  defp assign({:Intersection, members} = actual, expected, seen),
    do: choose(members, &assign(&1, expected, seen), {actual, expected})

  defp assign({:List, a}, {:List, b}, seen), do: assign(a, b, seen)

  defp assign({:Tuple, a}, {:Tuple, b}, seen) when length(a) == length(b),
    do: each(Enum.zip(a, b), fn {x, y} -> assign(x, y, seen) end)

  defp assign({:Map, actual} = a, {:Map, expected} = b, seen) do
    each(expected, fn {key, type} ->
      case Map.fetch(actual, key) do
        {:ok, source} -> assign(source, type, seen)
        :error -> {:error, {a, b}}
      end
    end)
  end

  defp assign({:Fn, a, r}, {:Fn, b, s}, seen) when length(a) == length(b) do
    with :ok <- assign({:Tuple, b}, {:Tuple, a}, seen), do: assign(r, s, seen)
  end

  defp assign(actual, expected, _seen), do: Infer.constrain(actual, expected)

  # Um argumento Never é uma prova de que a chamada é inalcançável.

  defp assign_dynamic(:Never, _seen), do: {:error, {:Dynamic, :Never}}

  defp assign_dynamic({:type_var, _} = expected, _seen), do: {:error, {:Dynamic, expected}}

  defp assign_dynamic({:infer, _} = expected, seen) do
    case resolved_target(expected) do
      ^expected ->
        Infer.constrain(:Dynamic, expected)

      :Dynamic ->
        :ok

      target ->
        with :ok <- assign(:Dynamic, target, seen), do: Infer.constrain(target, expected)
    end
  end

  defp assign_dynamic({:Fn, _, result} = expected, seen) do
    if rigid?(expected), do: {:error, {:Dynamic, expected}}, else: assign(:Dynamic, result, seen)
  end

  defp assign_dynamic({:List, item}, seen), do: assign(:Dynamic, item, seen)

  defp assign_dynamic({:Tuple, items}, seen), do: each(items, &assign(:Dynamic, &1, seen))

  defp assign_dynamic({:Map, fields}, seen),
    do: each(Map.values(fields), &assign(:Dynamic, &1, seen))

  defp assign_dynamic({:Rec, _, _} = expected, _seen) do
    if contains_fn?(expected) or rigid?(expected),
      do: {:error, {:Dynamic, expected}},
      else: :ok
  end

  defp assign_dynamic(expected, _seen) do
    if rigid?(expected), do: {:error, {:Dynamic, expected}}, else: :ok
  end

  defp contains_fn?({:Fn, _, _}), do: true

  defp contains_fn?(type), do: Type.any_child?(type, &contains_fn?/1)

  defp rigid?({:type_var, _}), do: true

  defp rigid?(type), do: Type.any_child?(type, &rigid?/1)

  defp each(items, run) do
    Enum.reduce_while(items, :ok, fn item, :ok ->
      case run.(item) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp choose(members, run, failure) do
    if Enum.any?(members, &(Infer.attempt(fn -> run.(&1) end) == :ok)),
      do: :ok,
      else: {:error, failure}
  end

  defp resolved_target(expected) do
    case Infer.coalesce(expected, :negative) do
      ^expected -> Infer.coalesce(expected)
      target -> target
    end
  end

  def narrow(node, actual, expected) do
    if gradual?(actual) or gradual?(expected) do
      source = Infer.runtime_type(actual)
      target = Infer.runtime_type(resolved_target(expected), :negative)

      if source == target or target in [:Unknown, :Dynamic] or Type.subtype?(source, target) do
        node
      else
        narrow_explicitly(node, source, target)
      end
    else
      node
    end
  end

  def runtime_parameter(expected), do: Infer.runtime_type(resolved_target(expected), :negative)

  def narrow_overload(node, signatures) do
    narrow_explicitly(node, :Dynamic, {:Intersection, signatures})
  end

  def narrow_explicitly(node, source, target), do: RuntimeCast.lower(node, source, target)

  def dynamic_value?(:Dynamic), do: true

  def dynamic_value?({tag, members}) when tag in [:Union, :Intersection],
    do: Enum.any?(members, &dynamic_value?/1)

  def dynamic_value?(_), do: false
end
