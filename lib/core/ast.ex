defmodule Core.AST do
  @moduledoc """
  **O que representa?** Módulos, folhas e coleções da AST, com metadados por nó.

  **Como macros usam esses nós?** Os construtores e conversores montam AST a partir de valores e trechos produzidos por templates.
  """

  # Top Level Module
  defmodule Module do
    @moduledoc """
    **O que representa?** Um módulo com nome, corpo e metadados.

    **Quem o monta?** O planejamento agrupa as formas do arquivo em módulos.
    """
    defstruct([:name, :body, meta: %{}])
  end

  # Literals & Estruturas
  defmodule Literal do
    @moduledoc """
    **O que representa?** Um valor imediato identificado por um tipo de literal.

    **Por que tem metadados?** Para manter a informação de origem usada por diagnósticos e emissão.
    """
    defstruct([:value, :type, meta: %{}])
  end

  defmodule Identifier do
    @moduledoc """
    **O que representa?** Um nome local com prefixo de módulo opcional.

    **Como o nome é usado?** `key/1` o transforma em chave e `text/1` recompõe sua grafia.
    """

    defstruct [:module, :name, meta: %{}]

    def key(%__MODULE__{module: nil, name: name}), do: name
    def key(%__MODULE__{module: module, name: name}), do: {module, name}

    def text(%__MODULE__{module: nil, name: name}) when is_atom(name), do: Atom.to_string(name)
    def text(%__MODULE__{module: nil, name: name}), do: inspect(name)
    def text(%__MODULE__{module: module, name: name}), do: "#{module}/#{name}"

    def module_name(%__MODULE__{module: nil, name: name}), do: name
    def module_name(%__MODULE__{} = identifier), do: identifier |> text() |> String.to_atom()
  end

  defmodule List do
    @moduledoc """
    **O que representa?** Uma forma entre parênteses com seus elementos.

    **Quem interpreta a cabeça?** A expansão e a checagem reconhecem a operação de acordo com o contexto.
    """
    defstruct([:elements, meta: %{}])
  end

  defmodule Map do
    @moduledoc """
    **O que representa?** Uma forma com pares de nós de chave e de valor.

    **A ordem é preservada na AST?** Os pares ficam em uma lista na ordem lida.
    """
    defstruct([:pairs, meta: %{}])
  end

  defmodule Tuple do
    @moduledoc """
    **O que representa?** Uma sequência entre colchetes.

    **Onde também é usada?** Em posições de sintaxe como parâmetros e vínculos locais.
    """
    defstruct([:elements, meta: %{}])
  end

  # -- Construtores de nós AST

  def identifier(name, meta \\ %{})

  def identifier({module, name}, meta), do: %Identifier{module: module, name: name, meta: meta}
  def identifier(name, meta) when is_atom(name), do: identifier(Atom.to_string(name), meta)

  def identifier(name, meta) when is_binary(name) do
    parts = String.split(name, "/")

    if length(parts) > 1 and "" not in parts do
      {path, [local]} = Enum.split(parts, -1)
      identifier({path |> Enum.join("/") |> String.to_atom(), String.to_atom(local)}, meta)
    else
      %Identifier{name: String.to_atom(name), meta: meta}
    end
  end

  def literal(value, type, meta \\ %{}), do: %Literal{value: value, type: type, meta: meta}
  def int(val, meta \\ %{}), do: %Literal{value: val, type: :Int, meta: meta}
  def float(val, meta \\ %{}), do: %Literal{value: val, type: :Float, meta: meta}
  def str(val, meta \\ %{}), do: %Literal{value: val, type: :Str, meta: meta}
  def key(val, meta \\ %{}), do: %Literal{value: val, type: :Key, meta: meta}
  def type_literal(val, meta \\ %{}), do: %Literal{value: val, type: :Type, meta: meta}

  def list(elements, meta \\ %{}) do
    %List{elements: Enum.map(to_elements(elements), &to_ast_node/1), meta: meta}
  end

  def tuple(elements, meta \\ %{}) do
    %Tuple{elements: Enum.map(to_elements(elements), &to_ast_node/1), meta: meta}
  end

  def map(pairs, meta \\ %{}) do
    pairs_list =
      cond do
        is_map(pairs) and not is_struct(pairs) ->
          Enum.map(pairs, fn {k, v} -> {to_ast_node(k), to_ast_node(v)} end)

        is_list(pairs) ->
          Enum.map(pairs, fn
            {k, v} -> {to_ast_node(k), to_ast_node(v)}
            [k, v] -> {to_ast_node(k), to_ast_node(v)}
          end)

        true ->
          []
      end

    %Map{pairs: pairs_list, meta: meta}
  end

  def call(head, args, meta \\ %{}) do
    args_list =
      case args do
        [single]
        when is_list(single) or is_tuple(single) or is_struct(single, List) or
               is_struct(single, Tuple) ->
          to_elements(single)

        other ->
          to_elements(other)
      end

    list([head | args_list], meta)
  end

  def module(name, body, meta \\ %{}) do
    %Module{name: to_atom_name(name), body: Enum.map(body, &to_ast_node/1), meta: meta}
  end

  defp to_elements(%List{elements: elements}), do: elements
  defp to_elements(%Tuple{elements: elements}), do: elements
  defp to_elements(elements) when is_tuple(elements), do: :erlang.tuple_to_list(elements)
  defp to_elements(elements) when is_list(elements), do: elements
  defp to_elements(elements), do: [elements]

  # -- Predicados de tipo de nó

  def identifier?(%Identifier{}), do: true
  def identifier?(_), do: false

  def literal?(%Literal{}), do: true
  def literal?(_), do: false

  def list?(%List{}), do: true
  def list?(_), do: false

  def tuple?(%Tuple{}), do: true
  def tuple?(_), do: false

  def map?(%Map{}), do: true
  def map?(_), do: false

  def module?(%Module{}), do: true
  def module?(_), do: false

  # -- Acessores de propriedades

  def node_name(%Identifier{} = node), do: Identifier.module_name(node)
  def node_name(%Module{name: name}), do: name
  def node_name(_), do: nil

  def node_value(%Literal{value: value}), do: value
  def node_value(_), do: nil

  def node_type(%Literal{type: type}), do: type
  def node_type(_), do: nil

  def node_elements(%List{elements: elements}), do: elements
  def node_elements(%Tuple{elements: elements}), do: elements
  def node_elements(_), do: []

  def node_pairs(%Map{pairs: pairs}), do: pairs
  def node_pairs(_), do: []

  def node_meta(%{meta: meta}), do: meta
  def node_meta(_), do: %{}

  # -- Normalização / Conversão de tipos primitivos em nós AST

  def to_ast_node(%_struct{} = node), do: node
  def to_ast_node(val) when is_integer(val), do: int(val)
  def to_ast_node(val) when is_float(val), do: float(val)
  def to_ast_node(val) when is_binary(val), do: str(val)
  def to_ast_node(val) when is_atom(val), do: identifier(val)
  def to_ast_node(list) when is_list(list), do: list(list)
  def to_ast_node(tuple) when is_tuple(tuple), do: tuple(tuple)
  def to_ast_node(%{} = map), do: map(map)
  def to_ast_node(other), do: other

  # -- Construtores auxiliares para avaliação de macros e quote

  @doc false
  def build_list(chunks, meta), do: %List{elements: :lists.append(chunks), meta: meta}

  @doc false
  def build_tuple(chunks, meta), do: %Tuple{elements: :lists.append(chunks), meta: meta}

  @doc false
  def build_map(pairs, meta) do
    %Map{pairs: Enum.map(pairs, fn [k, v] -> {k, v} end), meta: meta}
  end

  @doc false
  def splice_items(%Tuple{elements: items}, _meta), do: items
  def splice_items(%List{elements: items}, _meta), do: items
  def splice_items(list, _meta) when is_list(list), do: Enum.map(list, &to_ast/1)

  def splice_items(tuple, _meta) when is_tuple(tuple),
    do: tuple |> :erlang.tuple_to_list() |> Enum.map(&to_ast/1)

  def splice_items(_other, meta) do
    line = if is_map(meta), do: Elixir.Map.get(meta, :line, "?"), else: "?"
    raise "unquote-splicing espera lista ou tupla na linha #{line}"
  end

  @doc "Converte valores avaliados de volta em nós AST."
  def to_ast(%_struct{} = ast) when is_struct(ast), do: ast
  def to_ast(val) when is_integer(val), do: %Literal{type: :Int, value: val}
  def to_ast(val) when is_float(val), do: %Literal{type: :Float, value: val}
  def to_ast(val) when is_binary(val), do: %Literal{type: :Str, value: val}
  def to_ast(val) when is_atom(val), do: %Literal{type: :Key, value: val}
  def to_ast(list) when is_list(list), do: %List{elements: Enum.map(list, &to_ast/1)}

  def to_ast(tuple) when is_tuple(tuple),
    do: %Tuple{elements: tuple |> :erlang.tuple_to_list() |> Enum.map(&to_ast/1)}

  def to_ast(%{} = map),
    do: %Map{pairs: Enum.map(map, fn {k, v} -> {to_ast(k), to_ast(v)} end)}

  def to_ast(other), do: other

  defp to_atom_name(name) when is_atom(name), do: name
  defp to_atom_name(name) when is_binary(name), do: String.to_atom(name)
end
