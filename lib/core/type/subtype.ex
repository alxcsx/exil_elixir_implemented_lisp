defmodule Core.Type.Subtype do
  @moduledoc false

  alias Core.Type

  @doc """
  Verifica se o tipo `actual` é subtipo de `expected`.
  """
  def subtype?(actual, expected), do: subtype?(actual, expected, MapSet.new())

  def subtype?(:Dynamic, _, _seen), do: false
  def subtype?(_, :Dynamic, _seen), do: false
  def subtype?(:Never, _expected, _seen), do: true
  def subtype?(_actual, :Unknown, _seen), do: true

  def subtype?({:Union, alternatives}, expected, seen) do
    Enum.all?(alternatives, &subtype?(&1, expected, seen))
  end

  def subtype?({:Rec, _, _} = actual, {:Rec, _, _} = expected, seen) do
    if MapSet.member?(seen, {actual, expected}) do
      true
    else
      subtype?(
        Type.unfold(actual),
        Type.unfold(expected),
        MapSet.put(seen, {actual, expected})
      )
    end
  end

  def subtype?({:Rec, _, _} = actual, expected, seen) do
    if MapSet.member?(seen, {actual, expected}) do
      true
    else
      subtype?(Type.unfold(actual), expected, MapSet.put(seen, {actual, expected}))
    end
  end

  def subtype?(actual, {:Rec, _, _} = expected, seen) do
    if MapSet.member?(seen, {actual, expected}) do
      true
    else
      subtype?(actual, Type.unfold(expected), MapSet.put(seen, {actual, expected}))
    end
  end

  def subtype?(actual, {:Union, alternatives}, seen) do
    Enum.any?(alternatives, &subtype?(actual, &1, seen))
  end

  def subtype?(actual, {:Intersection, requirements}, seen) do
    Enum.all?(requirements, &subtype?(actual, &1, seen))
  end

  def subtype?({:Intersection, requirements}, {:Fn, [_], _} = expected, seen) do
    Enum.any?(requirements, &subtype?(&1, expected, seen)) or
      arrow_intersection_subtype?(requirements, expected)
  end

  def subtype?({:Intersection, requirements}, expected, seen) do
    Enum.any?(requirements, &subtype?(&1, expected, seen)) or
      case merge_map_requirements(requirements) do
        {:ok, merged} -> subtype?({:Map, merged}, expected, seen)
        :error -> false
      end
  end

  def subtype?({:Symbol, _value}, :Symbol, _seen), do: true

  def subtype?({:Tuple, actual}, {:Tuple, expected}, seen) do
    length(actual) == length(expected) and
      Enum.zip(actual, expected)
      |> Enum.all?(fn {element, required} -> subtype?(element, required, seen) end)
  end

  def subtype?({:Tuple, _elements}, :Tuple, _seen), do: true

  def subtype?({:Map, actual}, {:Map, expected}, seen) do
    Enum.all?(expected, fn {key, required_type} ->
      case Map.fetch(actual, key) do
        {:ok, actual_type} -> subtype?(actual_type, required_type, seen)
        :error -> false
      end
    end)
  end

  def subtype?({:Map, _fields}, :Map, _seen), do: true

  def subtype?({:List, actual}, {:List, expected}, seen),
    do: subtype?(actual, expected, seen)

  def subtype?({:List, _element}, :List, _seen), do: true

  def subtype?({:Fn, actual_args, actual_result}, {:Fn, expected_args, expected_result}, seen) do
    length(actual_args) == length(expected_args) and
      Enum.zip(actual_args, expected_args)
      |> Enum.all?(fn {actual_arg, expected_arg} -> subtype?(expected_arg, actual_arg, seen) end) and
      subtype?(actual_result, expected_result, seen)
  end

  def subtype?({:Fn, _arguments, _result}, :Fn, _seen), do: true

  def subtype?(type, type, _seen), do: true
  def subtype?(_actual, _expected, _seen), do: false

  defp arrow_intersection_subtype?(requirements, {:Fn, [domain], result}) do
    if Enum.all?(requirements, &match?({:Fn, [_], _}, &1)) do
      arrows = Enum.map(requirements, fn {:Fn, [arg], ret} -> {arg, ret} end)

      subtype?(domain, Type.union(Enum.map(arrows, &elem(&1, 0)))) and
        Enum.all?(subsets(arrows), fn subset ->
          rest = arrows -- subset

          rest == [] or subtype?(domain, Type.union(Enum.map(subset, &elem(&1, 0)))) or
            subtype?(
              Enum.reduce(tl(rest), elem(hd(rest), 1), fn {_, ret}, acc -> Type.meet(acc, ret) end),
              result
            )
        end)
    else
      false
    end
  end

  defp subsets([]), do: [[]]

  defp subsets([head | tail]) do
    rest = subsets(tail)
    rest ++ Enum.map(rest, &[head | &1])
  end

  @doc "Verifica se dois tipos podem descrever algum mesmo valor."
  def overlap?(:Never, _), do: false
  def overlap?(_, :Never), do: false
  def overlap?(:Dynamic, _), do: true
  def overlap?(_, :Dynamic), do: true
  def overlap?(:Unknown, _), do: true
  def overlap?(_, :Unknown), do: true
  def overlap?({:infer, _}, _), do: true
  def overlap?(_, {:infer, _}), do: true
  def overlap?({:type_var, _}, _), do: true
  def overlap?(_, {:type_var, _}), do: true
  def overlap?({:Union, members}, type), do: Enum.any?(members, &overlap?(&1, type))
  def overlap?(type, {:Union, members}), do: Enum.any?(members, &overlap?(type, &1))

  def overlap?({:Intersection, requirements}, type) do
    case merge_map_requirements(requirements) do
      {:ok, fields} -> overlap?({:Map, fields}, type)
      :error -> Enum.all?(requirements, &overlap?(&1, type))
    end
  end

  def overlap?(type, {:Intersection, requirements}),
    do: overlap?({:Intersection, requirements}, type)

  def overlap?({:Tuple, left}, {:Tuple, right}) do
    length(left) == length(right) and
      Enum.zip(left, right) |> Enum.all?(fn {a, b} -> overlap?(a, b) end)
  end

  def overlap?({:Map, left}, {:Map, right}) do
    Enum.all?(left, fn {key, type} ->
      case Map.fetch(right, key) do
        {:ok, other} -> overlap?(type, other)
        :error -> true
      end
    end)
  end

  def overlap?({:List, _}, {:List, _}), do: true

  def overlap?({:Fn, left, result} = actual, {:Fn, right, expected_result} = expected) do
    length(left) == length(right) and
      (subtype?(actual, expected) or subtype?(expected, actual) or
         ((has_type_var?(actual) or has_type_var?(expected)) and
            overlap?(result, expected_result)))
  end

  def overlap?({:Map, _}, :Map), do: true
  def overlap?(:Map, {:Map, _}), do: true
  def overlap?({:List, _}, :List), do: true
  def overlap?(:List, {:List, _}), do: true
  def overlap?({:Tuple, _}, :Tuple), do: true
  def overlap?(:Tuple, {:Tuple, _}), do: true
  def overlap?({:Fn, _, _}, :Fn), do: true
  def overlap?(:Fn, {:Fn, _, _}), do: true
  def overlap?(left, right), do: subtype?(left, right) or subtype?(right, left)

  defp has_type_var?({:type_var, _}), do: true
  defp has_type_var?(type), do: Type.any_child?(type, &has_type_var?/1)

  @doc "Verifica se uma assinatura polimórfica pode satisfazer um tipo de função concreto."
  def function_matches?(
        %{args: args, result: result} = signature,
        {:Fn, expected_args, _} = expected
      )
      when length(args) == length(expected_args) do
    bounds = Map.get(signature, :bounds, %{})

    case Enum.zip(args, expected_args)
         |> Enum.reduce_while({:ok, %{}}, fn {argument, required}, {:ok, substitutions} ->
           case match_function_input(argument, required, substitutions, bounds) do
             {:ok, next} -> {:cont, {:ok, next}}
             :error -> {:halt, :error}
           end
         end) do
      {:ok, substitutions} ->
        subtype?(Type.substitute({:Fn, args, result}, substitutions), expected)

      :error ->
        false
    end
  end

  def function_matches?(_, _), do: false

  defp match_function_input({:type_var, name}, required, substitutions, bounds) do
    bound = Map.get(bounds, name)
    current = Map.get(substitutions, name)

    choice =
      if is_nil(current) or current == required,
        do: required,
        else: {:Union, [current, required]}

    if is_nil(bound) or subtype?(choice, bound),
      do: {:ok, Map.put(substitutions, name, choice)},
      else: :error
  end

  defp match_function_input({:List, actual}, {:List, required}, substitutions, bounds),
    do: match_function_input(actual, required, substitutions, bounds)

  defp match_function_input({:Tuple, actual}, {:Tuple, required}, substitutions, bounds)
       when length(actual) == length(required) do
    Enum.zip(actual, required)
    |> Enum.reduce_while({:ok, substitutions}, fn {left, right}, {:ok, current} ->
      case match_function_input(left, right, current, bounds) do
        {:ok, next} -> {:cont, {:ok, next}}
        :error -> {:halt, :error}
      end
    end)
  end

  defp match_function_input({:Map, actual}, {:Map, required}, substitutions, bounds) do
    Enum.reduce_while(actual, {:ok, substitutions}, fn {key, type}, {:ok, current} ->
      case Map.fetch(required, key) do
        {:ok, expected} ->
          case match_function_input(type, expected, current, bounds) do
            {:ok, next} -> {:cont, {:ok, next}}
            :error -> {:halt, :error}
          end

        :error ->
          {:halt, :error}
      end
    end)
  end

  defp match_function_input(actual, required, substitutions, _bounds) do
    if subtype?(required, actual), do: {:ok, substitutions}, else: :error
  end

  @doc "Mescla múltiplos requisitos de mapa em interseção."
  def merge_map_requirements(types) do
    Enum.reduce_while(types, {:ok, %{}}, fn
      {:Map, fields}, {:ok, merged} ->
        combined =
          Map.merge(merged, fields, fn _key, left, right -> {:Intersection, [left, right]} end)

        {:cont, {:ok, combined}}

      _, {:ok, _} ->
        {:halt, :error}
    end)
  end
end
