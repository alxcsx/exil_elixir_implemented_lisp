defmodule Midfield.Check.Inference.Bindings.LetPattern do
  @moduledoc """
  **Como valida a desestruturação?** Exige que o tipo já garanta a forma do padrão.

  **Que tipo recebe cada nome?** O tipo do campo ou da posição em todos os membros possíveis.
  """

  import Midfield.Diagnostics.Diagnostic, only: [error: 2]

  alias Core.{AST, Env, Infer, Type}
  alias Core.AST.{Identifier, Literal, Tuple}
  alias Midfield.Check.Inference.Bindings.Binding

  def bind(%Identifier{module: nil, name: :_}, _binding, env), do: {:ok, env}
  def bind(%Identifier{} = name, binding, env), do: Binding.bind_name(name, env, binding)

  def bind(%Tuple{elements: elements, meta: meta}, %{type: type}, env) do
    shape = {:Tuple, List.duplicate(:Unknown, length(elements))}
    bind_fields(Enum.with_index(elements), shape, type, env, meta)
  end

  def bind(%AST.Map{pairs: pairs, meta: meta}, %{type: type}, env) do
    keys = for {%Literal{type: :Key, value: key}, _} <- pairs, is_atom(key), do: key

    if length(keys) == length(pairs) do
      fields = Enum.zip(Enum.map(pairs, &elem(&1, 1)), keys)
      shape = if keys == [], do: :Map, else: {:Map, Map.new(keys, &{&1, :Unknown})}
      bind_fields(fields, shape, type, env, meta)
    else
      error("chaves de padrão de mapa devem ser símbolos", meta)
    end
  end

  def bind(node, _binding, _env),
    do: error("padrão de let espera identificador, tupla ou mapa", AST.node_meta(node) || %{})

  defp bind_fields(patterns, shape, type, env, meta) do
    domain = known_shape(type, env)

    if Type.subtype?(domain, shape) do
      Enum.reduce_while(patterns, {:ok, env}, fn {pattern, key}, {:ok, current} ->
        case component(domain, key) do
          nil ->
            {:halt, shape_error(domain, shape, meta)}

          member ->
            binding = %{type: member, arity: Binding.arity_for_type(member)}

            case bind(pattern, binding, current) do
              {:ok, next} -> {:cont, {:ok, next}}
              {:error, _} = error -> {:halt, error}
            end
        end
      end)
    else
      shape_error(domain, shape, meta)
    end
  end

  defp shape_error(actual, required, meta) do
    error("padrão de let exige #{Type.format(required)}, recebeu #{Type.format(actual)}", meta)
  end

  defp known_shape({:infer, _} = type, _env), do: Infer.coalesce(type, :negative)

  defp known_shape({:type_var, name} = type, env) do
    case Env.get_type_bound(env, name) do
      nil -> type
      bound -> known_shape(bound, env)
    end
  end

  defp known_shape({tag, types}, env) when tag in [:Union, :Intersection],
    do: {tag, Enum.map(types, &known_shape(&1, env))}

  defp known_shape(type, _env), do: type

  defp component({:Tuple, elements}, key) when is_integer(key), do: Enum.at(elements, key)
  defp component({:Map, fields}, key), do: Map.get(fields, key)
  defp component({:Rec, _, _} = type, key), do: component(Type.unfold(type), key)

  defp component({:Union, types}, key),
    do: Type.union(Enum.map(types, &component(&1, key)))

  defp component({:Intersection, types}, key) do
    case Enum.map(types, &component(&1, key)) |> Enum.reject(&is_nil/1) do
      [] -> nil
      [first | rest] -> Enum.reduce(rest, first, &Type.meet/2)
    end
  end

  defp component(:Never, _key), do: :Never
  defp component(_, _key), do: nil
end
