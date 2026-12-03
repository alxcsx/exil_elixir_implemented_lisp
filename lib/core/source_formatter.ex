defmodule Core.SourceFormatter do
  @moduledoc """
  **Quando é usado?** Na inspeção de macros e na exibição da expansão tipada.

  **Como imprime nomes gerados?** Escolhe nomes que não colidem com os identificadores locais já presentes.
  """

  import Inspect.Algebra, except: [format: 2]
  alias Core.AST
  alias Core.AST.{Identifier, List, Literal, Module, Tuple}
  alias Core.Type

  def format(modules, width \\ 76) do
    names = printable_names(modules)

    modules
    |> Enum.map(&document(&1, names))
    |> fold_doc(fn left, right -> concat([left, line(), line(), right]) end)
    |> Inspect.Algebra.format(width)
    |> IO.iodata_to_binary()
  end

  defp document(%Module{body: forms, meta: %{line: 0}}, names),
    do: forms |> Enum.map(&document(&1, names)) |> fold_doc(&line/2)

  defp document(%Module{name: name, body: forms}, names) do
    title = "(def-module " <> Atom.to_string(name)
    children = Enum.map(forms, &document(&1, names))
    contents = fold_doc(children, &line/2)
    concat([title, nest(concat([line(), contents]), 2), ")"])
  end

  defp document(%Identifier{module: nil, name: name} = node, names) do
    case Map.fetch(names, name) do
      {:ok, printable} -> printable
      :error -> Identifier.text(node)
    end
  end

  defp document(%Identifier{} = node, _names), do: Identifier.text(node)

  defp document(%Literal{type: :Type, value: type}, _names),
    do: "(type-of " <> Type.format(type) <> ")"

  defp document(%Literal{type: :Str, value: value}, _names), do: quote_string(value)
  defp document(%Literal{type: :Key, value: value}, _names), do: ":" <> Atom.to_string(value)
  defp document(%Literal{value: value}, _names), do: to_string(value)

  defp document(
         %List{elements: [%Identifier{module: nil, name: head} | args]},
         names
       )
       when head in [:def, :fn, :let, :if, :"def-macro"] do
    {inline, body} =
      case head do
        :if -> Enum.split(args, 1)
        :"def-macro" -> Enum.split(args, 2)
        _ -> Enum.split(args, 1)
      end

    first = [Atom.to_string(head) | Enum.map(inline, &document(&1, names))]
    tail = Enum.map(body, &document(&1, names))
    layout("(", ")", first, tail)
  end

  defp document(%List{elements: elements}, names),
    do: collection("(", ")", Enum.map(elements, &document(&1, names)))

  defp document(%Tuple{elements: elements, meta: meta}, names) do
    children = Enum.map(elements, &document(&1, names))

    children =
      if is_integer(meta[:variadic]),
        do: Elixir.List.insert_at(children, meta[:variadic], "|"),
        else: children

    collection("[", "]", children)
  end

  defp document(%AST.Map{pairs: pairs}, names) do
    children =
      Enum.map(pairs, fn {key, value} ->
        group(concat([document(key, names), " ", document(value, names)]))
      end)

    collection("{", "}", children)
  end

  defp collection(open, close, []), do: open <> close
  defp collection(open, close, [first | rest]), do: layout(open, close, [first], rest)

  defp layout(open, close, first, rest) do
    front = fold_doc(first, fn left, right -> concat([left, " ", right]) end)
    tail = Enum.reduce(rest, empty(), fn item, acc -> concat([acc, break(" "), item]) end)
    group(concat([open, front, nest(tail, 2), close]))
  end

  defp quote_string(value) do
    escaped =
      value
      |> String.replace("\\", "\\\\")
      |> String.replace("\"", "\\\"")
      |> String.replace("\n", "\\n")
      |> String.replace("\t", "\\t")

    "\"" <> escaped <> "\""
  end

  defp printable_names(modules) do
    all = Enum.flat_map(modules, &names/1)
    {ordinary, generated} = Enum.split_with(all, &ordinary_name?/1)
    assigned = MapSet.new(ordinary, &Atom.to_string/1)

    {mapping, _, _} =
      generated
      |> Enum.uniq()
      |> Enum.reduce({%{}, assigned, 1}, fn name, {mapping, taken, index} ->
        {printed, index} = next_name(taken, index)
        {Map.put(mapping, name, printed), MapSet.put(taken, printed), index}
      end)

    mapping
  end

  defp next_name(taken, index) do
    name = "__generated_#{index}"
    if MapSet.member?(taken, name), do: next_name(taken, index + 1), else: {name, index + 1}
  end

  defp ordinary_name?(name) when is_atom(name) do
    not String.contains?(Atom.to_string(name), [" ", "\t", "\n"])
  end

  defp ordinary_name?(_), do: false

  defp names(%Identifier{module: nil, name: name}), do: [name]
  defp names(%Module{body: forms}), do: Enum.flat_map(forms, &names/1)

  defp names(%node{elements: elements}) when node in [List, Tuple],
    do: Enum.flat_map(elements, &names/1)

  defp names(%AST.Map{pairs: pairs}),
    do: Enum.flat_map(pairs, fn {key, value} -> names(key) ++ names(value) end)

  defp names(_), do: []
end
