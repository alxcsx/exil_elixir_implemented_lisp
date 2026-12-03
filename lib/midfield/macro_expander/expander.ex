defmodule Midfield.MacroExpander.Expander do
  @moduledoc false

  alias Core.AST
  alias Core.AST.{Identifier, List, Literal, Tuple}
  alias Core.Env
  alias Midfield.MacroExpander
  alias Midfield.MacroExpander.Quote

  @max_expansion_depth 128

  def expand_list(nodes, env) do
    {expanded_nodes, final_env} = Enum.map_reduce(nodes, env, &expand/2)
    filtered_nodes = Enum.reject(expanded_nodes, &is_nil/1)
    {filtered_nodes, final_env}
  end

  def expand(ast, env), do: expand(ast, env, 0)

  def expand(
        %List{elements: [%Identifier{name: :"def-macro"} | _]} = node,
        env,
        _depth
      ),
      do: expand_def_macro(node, env)

  def expand(%List{elements: [%Identifier{name: :quote}, template]}, env, _depth) do
    compiled = Quote.compile_quote(template, env)
    expand(compiled, env, 0)
  end

  def expand(%List{elements: [%Identifier{name: :quote} | args], meta: meta}, _env, _depth) do
    raise "quote espera exatamente 1 argumento na linha #{Quote.line_of(meta)}, recebeu #{length(args)}"
  end

  def expand(%List{elements: [%Identifier{name: :unquote} | _]} = node, _env, _depth),
    do: raise("unquote só pode ser usado dentro de quote na linha #{Quote.line_of(node.meta)}")

  def expand(%List{elements: [%Identifier{name: :"unquote-splicing"} | _]} = node, _env, _depth),
    do:
      raise(
        "unquote-splicing só pode ser usado dentro de quote na linha #{Quote.line_of(node.meta)}"
      )

  def expand(%List{elements: [%Identifier{name: :import} | _]} = node, env, depth),
    do: expand_import(node, env, depth)

  def expand(
        %List{
          elements: [%Identifier{name: :fn}, %Tuple{} | _]
        } = node,
        env,
        _depth
      ),
      do: expand_fn(node, env)

  def expand(
        %List{elements: [%Identifier{name: :let}, %Tuple{elements: bindings} | _]} = node,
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

  defp expand_def_macro(
         %List{
           elements: [
             %Identifier{name: :"def-macro"},
             %Identifier{name: macro_name},
             %Tuple{} = params_tuple | body
           ],
           meta: meta
         } = node,
         env
       ) do
    if body == [] do
      raise "macro #{macro_name} deve ter pelo menos um corpo na linha #{meta[:line]}"
    end

    {fixed, rest} = parse_macro_params!(params_tuple, meta)

    macro_node = %{
      name: macro_name,
      args: fixed,
      rest: rest,
      body: body,
      meta: node.meta,
      scope: Map.take(env, [:current_module, :imports, :aliases])
    }

    {nil, Env.put_macro(env, macro_name, macro_node)}
  end

  defp expand_def_macro(node, _env) do
    raise "sintaxe inválida para def-macro na linha #{node.meta[:line]}"
  end

  defp expand_import(
         %List{elements: [%Identifier{name: :import}, %Identifier{name: mod}]},
         env,
         _
       ) do
    new_env = Env.import_module(env, mod)
    {nil, new_env}
  end

  defp expand_import(
         %List{elements: [%Identifier{name: :import}, %Literal{type: :Str, value: path} | _]},
         _env,
         _depth
       ) do
    raise "import por caminho só no topo do módulo: #{path}"
  end

  defp expand_import(
         %List{
           elements: [
             %Identifier{name: :import},
             %Identifier{name: mod},
             %Identifier{name: :as},
             %Identifier{name: alias_name}
           ]
         },
         env,
         _depth
       ) do
    new_env = Env.alias_module(env, alias_name, mod)
    {nil, new_env}
  end

  defp expand_import(node, env, depth), do: expand_call(node, env, depth)

  defp expand_fn(
         %List{
           elements: [
             %Identifier{name: :fn} = head,
             %Tuple{elements: params} = params_node | body
           ]
         } = node,
         env
       ) do
    fn_env =
      Enum.reduce(params, Env.new(env), fn
        %Identifier{name: name}, acc -> Env.put_var(acc, name, true)
        _, acc -> acc
      end)

    {expanded_body, _} = expand_list(body, fn_env)
    {%List{node | elements: [head, params_node | expanded_body]}, env}
  end

  defp expand_let(
         %List{
           elements: [%Identifier{name: :let} = head, %Tuple{elements: bindings} = tup | body]
         } =
           node,
         env
       ) do
    {expanded_pairs, let_env} =
      bindings
      |> Enum.chunk_every(2)
      |> Enum.map_reduce(Env.new(env), fn [key, val], acc_env ->
        {expanded_val, next_env} = expand(val, acc_env, 0)

        next_env =
          case key do
            %Identifier{name: name} -> Env.put_var(next_env, name, true)
            _ -> next_env
          end

        {[key, expanded_val], next_env}
      end)

    {expanded_body, _} = expand_list(body, let_env)
    flat_bindings = Elixir.List.flatten(expanded_pairs)
    {%List{node | elements: [head, %Tuple{tup | elements: flat_bindings} | expanded_body]}, env}
  end

  defp expand_call(%List{elements: [%Identifier{name: fn_name} = head | args]} = node, env, depth) do
    if depth > @max_expansion_depth do
      raise "limite de expansão de macro excedido na linha #{node.meta[:line]} (possível recursão infinita)"
    end

    if not Env.has_var?(env, fn_name) and not Env.has_type?(env, fn_name) and
         Env.has_macro?(env, fn_name) do
      node |> macroexpand(env, depth) |> expand(env, depth + 1)
    else
      {expanded_args, new_env} = expand_list(args, env)
      {%List{node | elements: [head | expanded_args]}, new_env}
    end
  end

  def macroexpand_1(%List{elements: [%Identifier{name: fn_name} | args]} = node, env) do
    if Env.has_macro?(env, fn_name) do
      expand_macro_call(fn_name, args, env, node.meta)
    else
      node
    end
  end

  def macroexpand_1(ast, _env), do: ast

  def macroexpand(ast, env), do: macroexpand(ast, env, 0)

  defp macroexpand(%List{elements: [%Identifier{name: fn_name} | _]} = node, env, depth) do
    if Env.has_macro?(env, fn_name) do
      if depth > @max_expansion_depth do
        raise "limite de expansão de macro excedido na linha #{node.meta[:line]} (possível recursão infinita)"
      end

      node |> macroexpand_1(env) |> macroexpand(env, depth + 1)
    else
      node
    end
  end

  defp macroexpand(ast, _env, _depth), do: ast

  defp expand_macro_call(name, args, env, meta) do
    try do
      result = MacroExpander.apply_macro(name, args, env)
      stamp_macro(result, meta, name)
    rescue
      e ->
        raise "#{Exception.message(e)} na linha #{Quote.line_of(meta)} (na expansão de #{name})"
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

  defp stamp_macro(%module{} = node, meta, name) when module in [Identifier, Literal],
    do: %{node | meta: macro_meta(node.meta, meta, name)}

  defp stamp_macro(_, _, _), do: raise("macro retornou um valor que não é AST")

  defp macro_meta(original, call, name) do
    if call[:line],
      do: original |> Map.put(:line, call[:line]) |> Map.put(:macro, name),
      else: original
  end

  defp parse_macro_params!(%Tuple{elements: parameters}, meta) do
    {fixed, tail} = Enum.split_while(parameters, &identifier?/1)

    case tail do
      [] ->
        check_unique_params!(fixed, meta)
        {fixed, nil}

      [%Identifier{name: :|}, %Identifier{name: rest_name} = rest] when rest_name != :| ->
        check_unique_params!(fixed ++ [rest], meta)
        {fixed, rest}

      _ ->
        raise_at(
          "parâmetros devem ser identificadores, com | apenas antes do parâmetro final",
          meta
        )
    end
  end

  defp check_unique_params!(identifiers, meta) do
    names = Enum.map(identifiers, & &1.name)

    case names -- Enum.uniq(names) do
      [] ->
        :ok

      [dup | _] ->
        dup_node = Enum.find(identifiers, &(&1.name == dup))
        raise_at("declaração duplicada de #{dup}", dup_node.meta || meta)
    end
  end

  defp identifier?(%Identifier{name: name}) when name != :|, do: true
  defp identifier?(_), do: false

  defp raise_at(message, meta) do
    case Quote.line_of(meta) do
      "?" -> raise message
      line -> raise "#{message} na linha #{line}"
    end
  end
end
