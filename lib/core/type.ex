defmodule Core.Type do
  @moduledoc """
  **O que representa?** Primitivos e estruturas como funções, uniões, mapas e tipos recursivos.

  **Como os tipos são percorridos?** Operações sobre filhos imediatos permitem combinar, substituir e analisar componentes.
  """

  alias Core.AST
  alias Core.Type.{Format, Narrow, Subtype}

  @primitive_types [:Never, :Unknown, :Int, :Float, :Symbol, :Str, :List, :Tuple, :Map]

  defmodule FunctionValue do
    @moduledoc """
    **O que guarda?** Uma função executável acompanhada de uma assinatura.

    **Quem a usa?** O backend a usa na aplicação, na fronteira externa e na reflexão de tipos.
    """

    defstruct [:callable, :signature]
  end

  @doc "Retorna a lista de tipos primitivos da linguagem."
  def primitive_types, do: @primitive_types

  defdelegate format(type), to: Format
  defdelegate subtype?(actual, expected), to: Subtype
  defdelegate overlap?(left, right), to: Subtype
  defdelegate testable(type), to: Narrow
  defdelegate refine(type, pattern), to: Narrow
  defdelegate subtract(type, pattern), to: Narrow

  @doc "Calcula um supertipo comum."
  def join(left, right) do
    cond do
      subtype?(left, right) -> right
      subtype?(right, left) -> left
      match?({:Fn, _, _}, left) and match?({:Fn, _, _}, right) -> join_functions(left, right)
      true -> union([left, right])
    end
  end

  defp join_functions({:Fn, a, r}, {:Fn, b, s}) when length(a) == length(b),
    do: {:Fn, Enum.zip_with(a, b, &meet/2), join(r, s)}

  defp join_functions(left, right), do: union([left, right])

  @doc "Calcula um subtipo comum conservador."
  def meet(type, type), do: type

  def meet(left, right) do
    cond do
      subtype?(left, right) -> left
      subtype?(right, left) -> right
      primitive_disjoint?(left, right) -> :Never
      true -> {:Intersection, [left, right]}
    end
  end

  defp primitive_disjoint?(a, b),
    do: a in [:Int, :Float, :Str, :Symbol] and b in [:Int, :Float, :Str, :Symbol] and a != b

  @doc "Normaliza uma união de tipos."
  def union(types) do
    members =
      Enum.flat_map(types, &union_members/1)
      |> Enum.uniq()

    members =
      Enum.reduce(members, [], fn type, kept ->
        if Enum.any?(kept, &subtype?(type, &1)) do
          kept
        else
          Enum.reject(kept, &subtype?(&1, type)) ++ [type]
        end
      end)

    case members do
      [] -> :Never
      [type] -> type
      _ -> {:Union, members}
    end
  end

  defp union_members({:Union, members}), do: Enum.flat_map(members, &union_members/1)
  defp union_members(:Never), do: []
  defp union_members(type), do: [type]

  @doc "Substitui variáveis de tipo em uma estrutura de tipo."
  def substitute({:type_var, name}, substitutions),
    do: Map.get(substitutions, name, {:type_var, name})

  def substitute(type, substitutions),
    do: map_children(type, &substitute(&1, substitutions))

  @doc "Aplica uma função aos filhos imediatos de um tipo estrutural."
  def map_children({:List, element}, fun), do: {:List, fun.(element)}

  def map_children({:Fn, arguments, result}, fun),
    do: {:Fn, Enum.map(arguments, fun), fun.(result)}

  def map_children({:Map, fields}, fun),
    do: {:Map, Map.new(fields, fn {key, type} -> {key, fun.(type)} end)}

  def map_children({tag, types}, fun) when tag in [:Tuple, :Union, :Intersection],
    do: {tag, Enum.map(types, fun)}

  # Os argumentos registram a aplicação do alias. Self guarda só o identificador do vínculo.
  def map_children({:Rec, {name, id, arguments}, body}, fun),
    do: {:Rec, {name, id, Enum.map(arguments, fun)}, fun.(body)}

  def map_children({:Rec, key, body}, fun), do: {:Rec, key, fun.(body)}

  def map_children(type, _fun), do: type

  @doc "Desdobra um tipo recursivo substituindo referências a si mesmo pelo próprio Rec."
  def unfold({:Rec, key, body} = rec), do: replace_self(body, recursive_binder(key), rec)
  def unfold(type), do: type

  @doc false
  def recursive_binder({name, id, _arguments}), do: {name, id}
  def recursive_binder(key), do: key

  defp replace_self({:Self, key}, key, rec), do: rec

  defp replace_self({:Rec, inner_key, body} = inner, key, rec) do
    if recursive_binder(inner_key) == key,
      do: inner,
      else: {:Rec, inner_key, replace_self(body, key, rec)}
  end

  defp replace_self(type, key, rec), do: map_children(type, &replace_self(&1, key, rec))

  @doc "Aplica uma função com polaridade aos filhos imediatos de um tipo estrutural."
  def map_children_with_polarity({:Fn, arguments, result}, polarity, fun),
    do: {:Fn, Enum.map(arguments, &fun.(&1, flip_polarity(polarity))), fun.(result, polarity)}

  def map_children_with_polarity(type, polarity, fun),
    do: map_children(type, &fun.(&1, polarity))

  defp flip_polarity(:positive), do: :negative
  defp flip_polarity(:negative), do: :positive

  @doc "Acumula um valor sobre os filhos imediatos de um tipo estrutural."
  def fold_children({:List, element}, acc, fun), do: fun.(element, acc)

  def fold_children({:Fn, arguments, result}, acc, fun),
    do: Enum.reduce([result | arguments], acc, fun)

  def fold_children({:Map, fields}, acc, fun),
    do: Enum.reduce(Map.values(fields), acc, fun)

  def fold_children({tag, types}, acc, fun) when tag in [:Tuple, :Union, :Intersection],
    do: Enum.reduce(types, acc, fun)

  def fold_children({:Rec, _key, body}, acc, fun), do: fun.(body, acc)

  def fold_children(_type, acc, _fun), do: acc

  @doc false
  def any_child?(type, fun),
    do: fold_children(type, false, fn child, acc -> acc or fun.(child) end)

  @doc false
  def all_children?(type, fun),
    do: fold_children(type, true, fn child, acc -> acc and fun.(child) end)

  @doc """
  Inspeciona um valor Elixir em tempo de execução e devolve seu tipo canônico.
  """
  def of_value(val) when is_integer(val), do: :Int
  def of_value(val) when is_float(val), do: :Float
  def of_value(val) when is_binary(val), do: :Str
  def of_value(val) when is_atom(val), do: {:Symbol, val}

  def of_value(val) when is_tuple(val) do
    types = val |> :erlang.tuple_to_list() |> Enum.map(&of_value/1)
    {:Tuple, types}
  end

  def of_value(val) when is_list(val) do
    elem_types =
      val
      |> Enum.map(&of_value/1)
      |> Enum.uniq()

    case elem_types do
      [] -> {:List, :Unknown}
      [single] -> {:List, single}
      multiple -> {:List, {:Union, multiple}}
    end
  end

  def of_value(%FunctionValue{signature: %{args: args, result: result}}),
    do: {:Fn, args, result}

  def of_value(%_{} = struct) do
    fields =
      struct
      |> Map.from_struct()
      |> Map.new(fn {k, v} -> {k, of_value(v)} end)

    {:Map, fields}
  end

  def of_value(val) when is_map(val) do
    fields = Map.new(val, fn {k, v} -> {k, of_value(v)} end)
    {:Map, fields}
  end

  def of_value(val) when is_function(val) do
    {:arity, arity} = :erlang.fun_info(val, :arity)
    {:Fn, Elixir.List.duplicate(:Unknown, arity), :Unknown}
  end

  def of_value(_other), do: :Unknown

  @doc "Converte um tipo para a AST da sintaxe de tipos, desdobrando aliases recursivos um nível."
  def to_ast(type), do: to_ast(type, %{})

  defp to_ast(type, _rec_names)
       when type in [:Int, :Float, :Str, :Symbol, :List, :Tuple, :Map, :Fn, :Unknown, :Never],
       do: AST.identifier(type)

  defp to_ast({:Symbol, sym}, _rec_names), do: AST.key(sym)

  defp to_ast({:List, elem}, rec_names),
    do: AST.list([AST.identifier(:List), to_ast(elem, rec_names)])

  defp to_ast({:Tuple, elements}, rec_names),
    do: AST.tuple(Enum.map(elements, &to_ast(&1, rec_names)))

  defp to_ast({:Map, fields}, rec_names) do
    fields
    |> Enum.sort_by(fn {key, _} -> to_string(key) end)
    |> Enum.map(fn {key, value} -> {AST.key(key), to_ast(value, rec_names)} end)
    |> AST.map()
  end

  defp to_ast({:Fn, args, result}, rec_names) do
    AST.list([
      AST.identifier(:->),
      AST.tuple(Enum.map(args, &to_ast(&1, rec_names))),
      to_ast(result, rec_names)
    ])
  end

  defp to_ast({tag, members}, rec_names) when tag in [:Union, :Intersection] do
    op = if tag == :Union, do: :U, else: :&
    AST.list([AST.identifier(op) | Enum.map(members, &to_ast(&1, rec_names))])
  end

  defp to_ast({:type_var, name}, _rec_names), do: AST.identifier(name)

  defp to_ast({:Rec, key, body}, rec_names) do
    binder = recursive_binder(key)

    ref =
      case key do
        {name, _, arguments} when arguments != [] ->
          AST.list([AST.identifier(name) | Enum.map(arguments, &to_ast(&1, rec_names))])

        {name, _, _} ->
          AST.identifier(name)

        {name, _} ->
          AST.identifier(name)
      end

    to_ast(body, Map.put(rec_names, binder, ref))
  end

  defp to_ast({:Self, key}, rec_names) do
    Map.get_lazy(rec_names, recursive_binder(key), fn ->
      AST.identifier(elem(key, 0))
    end)
  end

  defp to_ast(other, _rec_names), do: raise("valor não é um tipo: #{inspect(other)}")
end

defimpl Inspect, for: Core.Type.FunctionValue do
  def inspect(%{signature: %{display_type: type}}, _opts),
    do: "#Função<#{Core.Type.format(type)}>"

  def inspect(%{signature: %{args: args, result: result}}, _opts) do
    "#Função<#{Core.Type.format({:Fn, args, result})}>"
  end

  def inspect(_, _opts), do: "#Função<>"
end
