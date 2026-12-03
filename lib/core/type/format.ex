defmodule Core.Type.Format do
  @moduledoc """
  **O que recebe?** Um tipo já representado na forma interna.

  **Como aparecem variáveis e aliases?** Variáveis inferidas ganham nomes curtos. Aliases recursivos mantêm o nome e os argumentos.
  """

  alias Core.Type

  @doc "Formata um tipo na sintaxe Exil."
  def format(type) do
    {type, _names} = name_inference_variables(simplify_display(type), %{})
    format_type(type)
  end

  defp name_inference_variables({:infer, id}, names) do
    names =
      Map.put_new_lazy(names, id, fn ->
        index = map_size(names)
        letter = <<?A + rem(index, 26)>>
        if index < 26, do: letter, else: letter <> Integer.to_string(div(index, 26))
      end)

    {{:display_variable, Map.fetch!(names, id)}, names}
  end

  defp name_inference_variables(type, names) when is_tuple(type) do
    {parts, names} = Enum.map_reduce(Tuple.to_list(type), names, &name_inference_variables/2)
    {List.to_tuple(parts), names}
  end

  defp name_inference_variables(type, names) when is_list(type),
    do: Enum.map_reduce(type, names, &name_inference_variables/2)

  defp name_inference_variables(type, names) when is_map(type) do
    {fields, names} = Enum.map_reduce(Enum.sort(type), names, &name_inference_variables/2)
    {Map.new(fields), names}
  end

  defp name_inference_variables(type, names), do: {type, names}

  defp simplify_display({:display_cycle, var}), do: var

  defp simplify_display({:Union, members}) do
    members |> Enum.map(&simplify_display/1) |> Type.union()
  end

  defp simplify_display({:Intersection, members}) do
    members =
      members
      |> Enum.flat_map(fn
        {:Intersection, nested} -> Enum.map(nested, &simplify_display/1)
        other -> [simplify_display(other)]
      end)
      |> Enum.flat_map(fn
        {:Intersection, nested} -> nested
        other -> [other]
      end)
      |> Enum.uniq()

    # Uma interseção negativa com um elo em aberto ainda tem os limites
    # concretos exibíveis. O elo só é omitido na mensagem.
    known = Enum.reject(members, &match?({:infer, _}, &1))
    members = if known == [], do: members, else: known

    case Enum.reject(members, fn candidate ->
           Enum.any?(
             members,
             &(&1 != candidate and Type.subtype?(&1, candidate) and
                 not Type.subtype?(candidate, &1))
           )
         end) do
      [only] -> only
      normalized -> {:Intersection, normalized}
    end
  end

  defp simplify_display(type), do: Type.map_children(type, &simplify_display/1)

  defp format_type({:display_variable, name}), do: name
  defp format_type({:type_var, name}) when is_atom(name), do: Atom.to_string(name)
  defp format_type({:type_var, _}), do: "T"
  defp format_type({:Symbol, value}), do: ":#{Atom.to_string(value)}"
  defp format_type({:List, type}), do: "(List #{format_type(type)})"
  defp format_type({:Tuple, types}), do: "[#{Enum.map_join(types, " ", &format_type/1)}]"

  defp format_type({:Map, fields}) do
    "{" <>
      Enum.map_join(Enum.sort(fields), " ", fn {key, type} -> ":#{key} #{format_type(type)}" end) <>
      "}"
  end

  defp format_type({:Fn, args, result}),
    do: "(-> [#{Enum.map_join(args, " ", &format_type/1)}] #{format_type(result)})"

  defp format_type({tag, types}) when tag in [:Union, :Intersection] do
    op = if tag == :Union, do: "U", else: "&"
    "(#{op} #{Enum.map_join(types, " ", &format_type/1)})"
  end

  defp format_type({:Rec, {name, _, arguments}, _}),
    do: "(#{name} #{Enum.map_join(arguments, " ", &format_type/1)})"

  defp format_type({:Rec, {name, _}, _}), do: Atom.to_string(name)
  defp format_type({:Self, {name, _}}), do: Atom.to_string(name)
  defp format_type(type) when is_atom(type), do: Atom.to_string(type)
  defp format_type(_), do: "tipo desconhecido"
end
