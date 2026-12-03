defmodule Midfield.Macros.Quote do
  @moduledoc """
  **Como incorpora um valor?** `unquote` avalia a expressão e converte o resultado para AST.

  **Como insere vários elementos?** `unquote-splicing` fornece um trecho de lista ou tupla para a coleção externa.
  """

  alias Core.AST
  alias Core.AST.{Identifier, List, Literal, Tuple}

  def expand_macro_body(%List{elements: [%Identifier{module: nil, name: :quote}, template]}, env) do
    compile_quote(template, env)
  end

  def expand_macro_body(%List{elements: [%Identifier{module: nil, name: :quote} | args]}, _env) do
    raise "quote espera exatamente 1 argumento, recebeu #{length(args)}"
  end

  def expand_macro_body(
        %List{elements: [%Identifier{} = head | args]} = node,
        env
      ) do
    expanded_args = Enum.map(args, &expand_macro_body(&1, env))
    %List{node | elements: [head | expanded_args]}
  end

  def expand_macro_body(%List{elements: elements} = node, env) do
    %List{node | elements: Enum.map(elements, &expand_macro_body(&1, env))}
  end

  def expand_macro_body(%Tuple{elements: elements} = node, env) do
    %Tuple{node | elements: Enum.map(elements, &expand_macro_body(&1, env))}
  end

  def expand_macro_body(%AST.Map{pairs: pairs} = node, env) do
    %AST.Map{
      node
      | pairs:
          Enum.map(pairs, fn {k, v} -> {expand_macro_body(k, env), expand_macro_body(v, env)} end)
    }
  end

  def expand_macro_body(other, _env), do: other

  def compile_quote(%List{elements: [%Identifier{module: nil, name: :unquote}, expr]}, env) do
    macro_ffi(:to_ast, [expand_macro_body(expr, env)])
  end

  def compile_quote(
        %List{elements: [%Identifier{module: nil, name: :unquote} | _], meta: meta},
        _env
      ) do
    raise "unquote deve receber exatamente um parâmetro na linha #{line_of(meta)}"
  end

  def compile_quote(
        %List{elements: [%Identifier{module: nil, name: :"unquote-splicing"} | _], meta: meta},
        _env
      ) do
    raise "unquote-splicing inválido na linha #{line_of(meta)}"
  end

  def compile_quote(%List{elements: elements, meta: meta}, env) do
    chunks = Enum.map(elements, &compile_quote_element(&1, env))
    macro_ffi(:build_list, [make_list(chunks), make_meta_node(meta)])
  end

  def compile_quote(%Tuple{elements: elements, meta: meta}, env) do
    chunks = Enum.map(elements, &compile_quote_element(&1, env))
    macro_ffi(:build_tuple, [make_list(chunks), make_meta_node(meta)])
  end

  def compile_quote(%AST.Map{pairs: pairs, meta: meta}, env) do
    compiled_pairs =
      Enum.map(pairs, fn {k, v} ->
        make_list([compile_quote(k, env), compile_quote(v, env)])
      end)

    macro_ffi(:build_map, [make_list(compiled_pairs), make_meta_node(meta)])
  end

  def compile_quote(%Identifier{module: module, name: name}, _env) when not is_nil(module) do
    macro_ffi(:identifier, [%Tuple{elements: [AST.key(module), AST.key(name)]}])
  end

  def compile_quote(%Identifier{name: name}, _env) do
    macro_ffi(:identifier, [%Literal{type: :Key, value: name}])
  end

  def compile_quote(%Literal{type: :Int, value: val}, _env) do
    macro_ffi(:int, [%Literal{type: :Int, value: val}])
  end

  def compile_quote(%Literal{type: :Float, value: val}, _env) do
    macro_ffi(:float, [%Literal{type: :Float, value: val}])
  end

  def compile_quote(%Literal{type: :Str, value: val}, _env) do
    macro_ffi(:str, [%Literal{type: :Str, value: val}])
  end

  def compile_quote(%Literal{type: :Key, value: val}, _env) do
    macro_ffi(:key, [%Literal{type: :Key, value: val}])
  end

  def compile_quote(%Literal{type: :Type, value: val}, _env) do
    macro_ffi(:type_literal, [%Literal{type: :Key, value: val}])
  end

  def compile_quote(leaf, _env) do
    macro_ffi(:to_ast, [leaf])
  end

  defp compile_quote_element(
         %List{elements: [%Identifier{module: nil, name: :"unquote-splicing"}, expr], meta: meta},
         env
       ) do
    macro_ffi(:splice_items, [expand_macro_body(expr, env), make_meta_node(meta)])
  end

  defp compile_quote_element(
         %List{elements: [%Identifier{module: nil, name: :"unquote-splicing"} | _], meta: meta},
         _env
       ) do
    raise "unquote-splicing inválido na linha #{line_of(meta)}"
  end

  defp compile_quote_element(elem, env) do
    make_list([compile_quote(elem, env)])
  end

  defp make_meta_node(meta) when is_map(meta) do
    pairs =
      meta
      |> Enum.filter(fn {k, _v} -> is_atom(k) end)
      |> Enum.map(fn {k, v} ->
        val_node =
          cond do
            is_integer(v) -> %Literal{type: :Int, value: v}
            is_float(v) -> %Literal{type: :Float, value: v}
            is_atom(v) -> %Literal{type: :Key, value: v}
            true -> %Literal{type: :Str, value: to_string(v)}
          end

        {%Literal{type: :Key, value: k}, val_node}
      end)

    %AST.Map{pairs: pairs, meta: %{}}
  end

  defp make_meta_node(_), do: %AST.Map{pairs: [], meta: %{}}

  defp macro_ffi(fun, args) do
    ffi = %List{
      elements: [
        %Identifier{name: :_unsafe_ffi},
        %Literal{type: :Key, value: Core.AST},
        %Literal{type: :Key, value: fun},
        %Literal{type: :Int, value: length(args)}
      ]
    }

    %List{elements: [ffi | args]}
  end

  defp make_list(elements, meta \\ %{}) do
    tuple_to_list = %List{
      elements: [
        %Identifier{name: :_unsafe_ffi},
        %Literal{type: :Key, value: :erlang},
        %Literal{type: :Key, value: :tuple_to_list},
        %Literal{type: :Int, value: 1}
      ],
      meta: meta
    }

    %List{elements: [tuple_to_list, %Tuple{elements: elements, meta: meta}], meta: meta}
  end

  def line_of(meta) when is_map(meta), do: Map.get(meta, :line, "?")

  def line_of(_), do: "?"
end
