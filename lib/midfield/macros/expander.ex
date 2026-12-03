defmodule Midfield.Macros.Expander do
  @moduledoc """
  **Como encontra uma macro?** Consulta o ambiente respeitando o escopo dos vínculos durante a expansão completa.

  **O que acontece com o resultado?** Marca os nós gerados com a origem da chamada e continua a travessia.
  """

  alias Core.{AST, Env}
  alias Core.AST.{Identifier, List, Literal, Tuple}
  alias Midfield.Constants.Limits
  alias Midfield.Macros.{Definition, MacroExpander, Quote}

  def expand_list(nodes, env) do
    {expanded_nodes, final_env} = Enum.map_reduce(nodes, env, &expand/2)
    filtered_nodes = Enum.reject(expanded_nodes, &is_nil/1)
    {filtered_nodes, final_env}
  end

  def expand(ast, env), do: expand(ast, env, 0)

  def expand(
        %List{elements: [%Identifier{module: nil, name: :"def-macro"} | _]} = node,
        env,
        _depth
      ),
      do: Definition.expand_def_macro(node, env)

  def expand(%List{elements: [%Identifier{module: nil, name: :quote}, template]}, env, _depth) do
    compiled = Quote.compile_quote(template, env)
    expand(compiled, env, 0)
  end

  def expand(
        %List{elements: [%Identifier{module: nil, name: :quote} | args], meta: meta},
        _env,
        _depth
      ) do
    raise "quote espera exatamente 1 argumento na linha #{Quote.line_of(meta)}, recebeu #{length(args)}"
  end

  def expand(
        %List{elements: [%Identifier{module: nil, name: :unquote} | _]} = node,
        _env,
        _depth
      ),
      do: raise("unquote só pode ser usado dentro de quote na linha #{Quote.line_of(node.meta)}")

  def expand(
        %List{elements: [%Identifier{module: nil, name: :"unquote-splicing"} | _]} = node,
        _env,
        _depth
      ),
      do:
        raise(
          "unquote-splicing só pode ser usado dentro de quote na linha #{Quote.line_of(node.meta)}"
        )

  def expand(%List{elements: [%Identifier{module: nil, name: :import} | _]} = node, env, depth),
    do: expand_import(node, env, depth)

  def expand(
        %List{
          elements: [%Identifier{module: nil, name: :fn}, %Tuple{} | _]
        } = node,
        env,
        _depth
      ),
      do: expand_fn(node, env)

  def expand(
        %List{elements: [%Identifier{module: nil, name: :let}, %Tuple{elements: bindings} | _]} =
          node,
        env,
        _depth
      )
      when rem(length(bindings), 2) == 0,
      do: expand_let(node, env)

  def expand(%List{elements: [%Identifier{} | _]} = node, env, depth),
    do: expand_call(node, env, depth)

  def expand(%List{elements: elements} = node, env, _depth) do
    {expanded_elements, new_env} = expand_list(elements, env)
    {%AST.List{node | elements: expanded_elements}, new_env}
  end

  def expand(%Tuple{elements: elements} = node, env, _depth) do
    {expanded_elements, new_env} = expand_list(elements, env)
    {%Tuple{node | elements: expanded_elements}, new_env}
  end

  def expand(%AST.Map{pairs: pairs} = node, env, _depth) do
    {expanded_pairs, new_env} =
      Enum.map_reduce(pairs, env, fn {key, value}, current_env ->
        {k, env1} = expand(key, current_env, 0)
        {v, env2} = expand(value, env1, 0)
        {{k, v}, env2}
      end)

    {%AST.Map{node | pairs: expanded_pairs}, new_env}
  end

  def expand(ast, env, _depth), do: {ast, env}

  defp expand_import(
         %List{elements: [%Identifier{module: nil, name: :import}, %Identifier{} = target]},
         env,
         _
       ) do
    new_env = Env.import_module(env, Identifier.module_name(target))
    {nil, new_env}
  end

  defp expand_import(
         %List{
           elements: [
             %Identifier{module: nil, name: :import},
             %Literal{type: :Str, value: path} | _
           ]
         },
         _env,
         _depth
       ) do
    raise "import por caminho só no topo do módulo: #{path}"
  end

  defp expand_import(
         %List{
           elements: [
             %Identifier{module: nil, name: :import},
             %Identifier{} = target,
             %Identifier{module: nil, name: :as},
             %Identifier{} = alias_name
           ]
         },
         env,
         _depth
       ) do
    new_env =
      Env.alias_module(env, Identifier.module_name(alias_name), Identifier.module_name(target))

    {nil, new_env}
  end

  defp expand_import(node, env, depth), do: expand_call(node, env, depth)

  defp expand_fn(
         %List{
           elements: [
             %Identifier{module: nil, name: :fn} = head,
             %Tuple{elements: params} = params_node | body
           ]
         } = node,
         env
       ) do
    fn_env =
      Enum.reduce(params, Env.new(env), fn
        %Identifier{module: nil, name: name}, acc -> Env.put_var(acc, name, true)
        _, acc -> acc
      end)

    {expanded_body, _} = expand_list(body, fn_env)
    {%List{node | elements: [head, params_node | expanded_body]}, env}
  end

  defp expand_let(
         %List{
           elements: [
             %Identifier{module: nil, name: :let} = head,
             %Tuple{elements: bindings} = tup | body
           ]
         } =
           node,
         env
       ) do
    {expanded_pairs, let_env} =
      bindings
      |> Enum.chunk_every(2)
      |> Enum.map_reduce(Env.new(env), fn [pattern, value], acc_env ->
        {expanded_value, next_env} = expand(value, acc_env, 0)
        {[pattern, expanded_value], bind_pattern(pattern, next_env)}
      end)

    {expanded_body, _} = expand_list(body, let_env)
    flat_bindings = Elixir.List.flatten(expanded_pairs)
    {%List{node | elements: [head, %Tuple{tup | elements: flat_bindings} | expanded_body]}, env}
  end

  defp bind_pattern(%Identifier{module: nil, name: name}, env) when name != :_,
    do: Env.put_var(env, name, true)

  defp bind_pattern(%Tuple{elements: elements}, env),
    do: Enum.reduce(elements, env, &bind_pattern/2)

  defp bind_pattern(%AST.Map{pairs: pairs}, env),
    do: Enum.reduce(pairs, env, fn {_key, value}, current -> bind_pattern(value, current) end)

  defp bind_pattern(_node, env), do: env

  defp expand_call(%List{elements: [%Identifier{} = head | args]} = node, env, depth) do
    if depth > Limits.max_expansion_depth() do
      raise "limite de expansão de macro excedido na linha #{node.meta[:line]} (possível recursão infinita)"
    end

    if not Env.has_var?(env, head) and not Env.has_type?(env, head) and
         Env.has_macro?(env, head) do
      node |> macroexpand(env, depth) |> expand(env, depth + 1)
    else
      {expanded_args, new_env} = expand_list(args, env)
      {%List{node | elements: [head | expanded_args]}, new_env}
    end
  end

  def macroexpand_1(%List{elements: [%Identifier{} = head | args]} = node, env) do
    if Env.has_macro?(env, head) do
      expand_macro_call(head, args, env, node.meta)
    else
      node
    end
  end

  def macroexpand_1(ast, _env), do: ast

  def macroexpand(ast, env), do: macroexpand(ast, env, 0)

  defp macroexpand(%List{elements: [%Identifier{} = head | _]} = node, env, depth) do
    if Env.has_macro?(env, head) do
      if depth > Limits.max_expansion_depth() do
        raise "limite de expansão de macro excedido na linha #{node.meta[:line]} (possível recursão infinita)"
      end

      node |> macroexpand_1(env) |> macroexpand(env, depth + 1)
    else
      node
    end
  end

  defp macroexpand(ast, _env, _depth), do: ast

  defp expand_macro_call(head, args, env, meta) do
    try do
      result = MacroExpander.apply_macro(head, args, env)
      stamp_macro(result, meta, Identifier.text(head))
    rescue
      e ->
        raise "#{Exception.message(e)} na linha #{Quote.line_of(meta)} (na expansão de #{Identifier.text(head)})"
    end
  end

  defp stamp_macro(%List{elements: elements} = node, meta, name),
    do: %{
      node
      | elements: Enum.map(elements, &stamp_macro(&1, meta, name)),
        meta: macro_meta(node.meta, meta, name)
    }

  defp stamp_macro(%Tuple{elements: elements} = node, meta, name),
    do: %{
      node
      | elements: Enum.map(elements, &stamp_macro(&1, meta, name)),
        meta: macro_meta(node.meta, meta, name)
    }

  defp stamp_macro(%AST.Map{pairs: pairs} = node, meta, name),
    do: %{
      node
      | pairs:
          Enum.map(pairs, fn {k, v} ->
            {stamp_macro(k, meta, name), stamp_macro(v, meta, name)}
          end),
        meta: macro_meta(node.meta, meta, name)
    }

  defp stamp_macro(%AST.Module{name: nil, body: forms} = node, meta, name),
    do: %{
      node
      | body: Enum.map(forms, &stamp_macro(&1, meta, name)),
        meta: macro_meta(node.meta, meta, name)
    }

  defp stamp_macro(%module{} = node, meta, name) when module in [Identifier, Literal],
    do: %{node | meta: macro_meta(node.meta, meta, name)}

  defp stamp_macro(_, _, _), do: raise("macro retornou um valor que não é AST")

  defp macro_meta(original, call, name) do
    if call[:line],
      do: original |> Map.put(:line, call[:line]) |> Map.put(:macro, name),
      else: original
  end
end
