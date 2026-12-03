defmodule Midfield.Gradual do
  @moduledoc false

  alias Core.{Infer, Type}
  alias Midfield.RuntimeCast

  def gradual?(type) do
    Type.gradual?(type) or Type.gradual?(Infer.coalesce(type)) or
      Type.gradual?(Infer.coalesce(type, :negative))
  end

  def constrain(actual, expected) do
    if gradual?(actual) or gradual?(expected) do
      assign(actual, expected)
    else
      Infer.constrain(actual, expected)
    end
  end

  defp assign(type, type), do: :ok
  defp assign({:type_var, _} = actual, expected), do: Infer.constrain(actual, expected)
  # Um argumento Never é uma prova de que a chamada é inalcançável.
  defp assign(:Dynamic, :Never), do: {:error, {:Dynamic, :Never}}

  defp assign(:Dynamic, {:type_var, _} = expected), do: {:error, {:Dynamic, expected}}
  defp assign(_, :Dynamic), do: :ok

  defp assign(:Dynamic, {:infer, _} = expected) do
    case resolved_target(expected) do
      ^expected ->
        Infer.constrain(:Dynamic, expected)

      :Dynamic ->
        :ok

      target ->
        with :ok <- assign(:Dynamic, target), do: Infer.constrain(target, expected)
    end
  end

  defp assign(:Dynamic, {:Fn, _, result} = expected) do
    if rigid?(expected), do: {:error, {:Dynamic, expected}}, else: assign(:Dynamic, result)
  end

  defp assign(:Dynamic, {:List, item}), do: assign(:Dynamic, item)

  defp assign(:Dynamic, {:Tuple, items}), do: each(items, &assign(:Dynamic, &1))

  defp assign(:Dynamic, {:Map, fields}), do: each(Map.values(fields), &assign(:Dynamic, &1))

  defp assign(:Dynamic, expected) do
    if rigid?(expected), do: {:error, {:Dynamic, expected}}, else: :ok
  end

  defp assign({:infer, _} = actual, expected) do
    resolved = Infer.coalesce(actual)

    if Type.gradual?(resolved),
      do: assign(resolved, expected),
      else: Infer.constrain(actual, expected)
  end

  defp assign(actual, {:infer, _} = expected) do
    case Infer.coalesce(expected, :negative) do
      ^expected ->
        Infer.constrain(actual, expected)

      target ->
        with :ok <- assign(actual, target) do
          # Use os limites estáticos no grafo. A expressão original recebe o cast.
          Infer.constrain(target, expected)
        end
    end
  end

  defp assign({:Union, members}, expected),
    do: each(members, &assign(&1, expected))

  defp assign(actual, {:Union, members} = expected),
    do: choose(members, &assign(actual, &1), {actual, expected})

  defp assign(actual, {:Intersection, members}),
    do: each(members, &assign(actual, &1))

  defp assign({:Intersection, members} = actual, expected),
    do: choose(members, &assign(&1, expected), {actual, expected})

  defp assign({:List, a}, {:List, b}), do: assign(a, b)

  defp assign({:Tuple, a}, {:Tuple, b}) when length(a) == length(b),
    do: each(Enum.zip(a, b), fn {x, y} -> assign(x, y) end)

  defp assign({:Map, actual} = a, {:Map, expected} = b) do
    each(expected, fn {key, type} ->
      case Map.fetch(actual, key) do
        {:ok, source} -> assign(source, type)
        :error -> {:error, {a, b}}
      end
    end)
  end

  defp assign({:Fn, a, r}, {:Fn, b, s}) when length(a) == length(b) do
    with :ok <- assign({:Tuple, b}, {:Tuple, a}), do: assign(r, s)
  end

  defp assign(actual, expected), do: Infer.constrain(actual, expected)

  defp rigid?({:type_var, _}), do: true
  defp rigid?({:Fn, args, ret}), do: Enum.any?([ret | args], &rigid?/1)
  defp rigid?({:Map, fields}), do: Enum.any?(Map.values(fields), &rigid?/1)
  defp rigid?({:List, item}), do: rigid?(item)

  defp rigid?({tag, items}) when tag in [:Tuple, :Union, :Intersection],
    do: Enum.any?(items, &rigid?/1)

  defp rigid?(_), do: false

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
