defmodule Midfield.MacroExpander do
  @moduledoc """
  Fase de macro: reconhece `def-macro`, `quote`, `unquote` e
  `unquote-splicing`, expandindo chamadas de macros procedurais.
  """
  alias Core.Env
  alias Core.AST
  alias Core.AST.{List, Identifier, Literal, Tuple}
  alias Core.RuntimeEnv
  alias Core.RuntimeEnv.DeferredDefinition
  alias Midfield.{DefinitionReadiness, Desugar, TypeChecker}

  @max_expansion_depth 128

  def run(%AST.Module{body: trees} = root, env) do
    try do
      forward_env = TypeChecker.collect_forward_signatures(trees, env)

      {expanded_trees, expansion_env} =
        Backend.Runtime.with_expansion_cache(fn ->
          Enum.map_reduce(trees, forward_env, &expand_module_form/2)
        end)

      final_env = %{
        expansion_env
        | types: env.types,
          defs: env.defs,
          forward_signatures: env.forward_signatures,
          runtime_env: env.runtime_env
      }

      {:ok, %AST.Module{root | body: Enum.reject(expanded_trees, &is_nil/1)}, final_env}
    rescue
      e in RuntimeError -> {:error, e.message}
    end
  end

  def run(ast, env) do
    try do
      {expanded, final_env} = expand(ast, env)
      {:ok, expanded, final_env}
    rescue
      e in RuntimeError -> {:error, e.message}
    end
  end

  @doc false
  def inspect_module(%AST.Module{} = module, env, mode) do
    initial = TypeChecker.collect_forward_signatures(module.body, env)

    try do
      {forms, prepared_env} =
        Backend.Runtime.with_expansion_cache(fn ->
          Enum.map_reduce(module.body, initial, fn form, current ->
            case mode do
              :once -> inspect_step(form, current)
              :full -> expand_module_form(form, current, :inspection)
              :typed -> expand_module_form(form, current)
            end
          end)
        end)

      expanded = %{module | body: Enum.reject(forms, &is_nil/1)}

      case mode do
        :typed ->
          checker_env = %{prepared_env | types: env.types, defs: env.defs}

          with {:ok, desugared} <- Desugar.run(expanded),
               {:ok, checked, checked_env} <- TypeChecker.run(desugared, checker_env) do
            {:ok, checked, %{checked_env | forward_signatures: env.forward_signatures}}
          end

        _ ->
          {:ok, expanded, %{prepared_env | forward_signatures: env.forward_signatures}}
      end
    rescue
      error in RuntimeError -> {:error, error.message}
    end
  end

  defp inspect_step(form, env) do
    once = macroexpand_1(form, env)

    case once do
      %List{elements: [%Identifier{name: name} | _]}
      when name in [:"def-macro", :import] ->
        expand_module_form(once, env, :inspection)

      %List{elements: [%Identifier{name: name} | _]}
      when name in [:def, :spec, :"def-type"] ->
        prepare_expanded_form(once, env, :inspection)

      _ ->
        {once, env}
    end
  end

  # As macros veem as declarações anteriores no mesmo ambiente de tipos.
  # Um def só é avaliado durante a expansão se o corpo da macro o consultar.
  defp expand_module_form(form, env, mode \\ :check) do
    {expanded, next_env} = expand(form, env)
    next_env = check_new_macros(env, next_env)
    prepare_expanded_form(expanded, next_env, mode)
  end

  defp prepare_expanded_form(expanded, next_env, mode) do
    with {:ok, desugared} <- Desugar.run(expanded),
         {:ok, declaration, checked_env} <- TypeChecker.prepare_declaration(desugared, next_env) do
      {expanded, defer_definition(declaration, checked_env)}
    else
      {:error, _message} when mode == :inspection -> {expanded, next_env}
      {:error, message} -> raise message
    end
  end

  defp defer_definition(
         %List{elements: [%Identifier{name: :def}, %Identifier{name: name}, _]} = form,
         env
       ) do
    runtime = RuntimeEnv.from_compile_env(env)
    deferred = %DeferredDefinition{id: make_ref(), form: form, env: runtime}
    %{env | runtime_env: RuntimeEnv.put_def(runtime, name, deferred)}
  end

  defp defer_definition(_form, env), do: env

  defp check_new_macros(previous, env) do
    macros =
      Map.new(env.macros, fn {key, macro} ->
        if Map.get(previous.macros, key) == macro do
          {key, macro}
        else
          {key, Map.put(macro, :checked_body, check_macro_body!(macro, previous))}
        end
      end)

    %{env | macros: macros}
  end

  defp check_macro_body!(macro, env) do
    forms = Enum.map(macro.body, &expand_macro_body(&1, env))
    {expanded, _} = expand_list(forms, env)
    parameters = macro.args ++ if(macro.rest, do: [macro.rest], else: [])

    with {:ok, desugared} <- Desugar.run(expanded),
         {:ok, checked} <- TypeChecker.check_macro_body(desugared, parameters, env) do
      checked
    else
      {:error, message} -> raise message <> " (no corpo de #{macro.name})"
    end
  end

  def expand_list(nodes, env) do
    {expanded_nodes, final_env} = Enum.map_reduce(nodes, env, &expand/2)
    filtered_nodes = Enum.reject(expanded_nodes, &is_nil/1)
    {filtered_nodes, final_env}
  end

  def expand(ast, env), do: expand(ast, env, 0)

  def expand(
        %List{
          elements: [
            %Identifier{name: :"def-macro"},
            %Identifier{name: macro_name},
            %Tuple{} = params_tuple | body
          ],
          meta: meta
        } = node,
        env,
        _depth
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

  def expand(%List{elements: [%Identifier{name: :"def-macro"} | _]} = node, _env, _depth) do
    raise "sintaxe inválida para def-macro na linha #{node.meta[:line]}"
  end

  def expand(%List{elements: [%Identifier{name: :quote}, template]}, env, _depth) do
    compiled = compile_quote(template, env)
    expand(compiled, env, 0)
  end

  def expand(%List{elements: [%Identifier{name: :quote} | args], meta: meta}, _env, _depth) do
    raise "quote espera exatamente 1 argumento na linha #{line_of(meta)}, recebeu #{length(args)}"
  end

  def expand(%List{elements: [%Identifier{name: :unquote} | _]} = node, _env, _depth),
    do: raise("unquote só pode ser usado dentro de quote na linha #{line_of(node.meta)}")

  def expand(%List{elements: [%Identifier{name: :"unquote-splicing"} | _]} = node, _env, _depth),
    do: raise("unquote-splicing só pode ser usado dentro de quote na linha #{line_of(node.meta)}")

  def expand(%List{elements: [%Identifier{name: :import}, %Identifier{name: mod}]}, env, _depth) do
    new_env = Env.import_module(env, mod)
    {nil, new_env}
  end

  def expand(
        %List{elements: [%Identifier{name: :import}, %Literal{type: :Str, value: path} | _]},
        _env,
        _depth
      ) do
    raise "import por caminho só no topo do módulo: #{path}"
  end

  def expand(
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

  def expand(
        %List{
          elements: [%Identifier{name: :fn} = head, %Tuple{elements: params} = params_node | body]
        } =
          node,
        env,
        _depth
      ) do
    fn_env =
      Enum.reduce(params, Env.new(env), fn
        %Identifier{name: name}, acc -> Env.put_var(acc, name, true)
        _, acc -> acc
      end)

    {expanded_body, _} = expand_list(body, fn_env)
    {%List{node | elements: [head, params_node | expanded_body]}, env}
  end

  def expand(
        %List{elements: [%Identifier{name: :let} = head, %Tuple{elements: bindings} = tup | body]} =
          node,
        env,
        _depth
      )
      when rem(length(bindings), 2) == 0 do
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

  def expand(%List{elements: [%Identifier{name: fn_name} = head | args]} = node, env, depth) do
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

  @doc "Expande uma chamada de macro um único nível. Se não for macro, devolve o nó inalterado."
  def macroexpand_1(%List{elements: [%Identifier{name: fn_name} | args]} = node, env) do
    if Env.has_macro?(env, fn_name) do
      expand_macro_call(fn_name, args, env, node.meta)
    else
      node
    end
  end

  def macroexpand_1(ast, _env), do: ast

  @doc "Expande chamadas de macro no topo repetidamente até que a forma não seja mais uma macro."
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
      result = apply_macro(name, args, env)
      stamp_macro(result, meta, name)
    rescue
      e -> raise "#{Exception.message(e)} na linha #{line_of(meta)} (na expansão de #{name})"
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

  def apply_macro(macro_name, call_args, parent_env) do
    macro_node = Env.get_macro(parent_env, macro_name)

    if is_nil(macro_node) do
      raise "macro desconhecida: #{macro_name}"
    end

    fixed_count = length(macro_node.args)

    if (is_nil(macro_node.rest) and fixed_count != length(call_args)) or
         (not is_nil(macro_node.rest) and fixed_count > length(call_args)) do
      expectation = if macro_node.rest, do: "at least #{fixed_count}", else: fixed_count
      raise "Macro #{macro_name} expected #{expectation} arguments, got #{length(call_args)}"
    end

    bindings =
      macro_node.args
      |> Enum.map(& &1.name)
      |> Enum.zip(call_args)
      |> Map.new()

    bindings =
      if macro_node.rest do
        Map.put(bindings, macro_node.rest.name, %List{
          elements: Enum.drop(call_args, fixed_count)
        })
      else
        bindings
      end

    child_env =
      Core.RuntimeEnv.from_compile_env(parent_env)
      |> Map.merge(Map.get(macro_node, :scope, %{}))
      |> Core.RuntimeEnv.put_vars(bindings)

    compiled_body =
      Map.get_lazy(macro_node, :checked_body, fn -> check_macro_body!(macro_node, parent_env) end)

    case DefinitionReadiness.check(compiled_body, parent_env) do
      :ok -> :ok
      {:error, message} -> raise message
    end

    {result, _} = Backend.Compiler.eval(compiled_body, child_env)
    Core.AST.to_ast(result)
  end

  # -- Expansão de `quote` e chamadas variádicas dentro do corpo da macro

  defp expand_macro_body(%List{elements: [%Identifier{name: :quote}, template]}, env) do
    compile_quote(template, env)
  end

  defp expand_macro_body(%List{elements: [%Identifier{name: :quote} | args]}, _env) do
    raise "quote espera exatamente 1 argumento, recebeu #{length(args)}"
  end

  defp expand_macro_body(
         %List{elements: [%Identifier{} = head | args]} = node,
         env
       ) do
    expanded_args = Enum.map(args, &expand_macro_body(&1, env))
    %List{node | elements: [head | expanded_args]}
  end

  defp expand_macro_body(%List{elements: elements} = node, env) do
    %List{node | elements: Enum.map(elements, &expand_macro_body(&1, env))}
  end

  defp expand_macro_body(%Tuple{elements: elements} = node, env) do
    %Tuple{node | elements: Enum.map(elements, &expand_macro_body(&1, env))}
  end

  defp expand_macro_body(%AST.Map{pairs: pairs} = node, env) do
    %AST.Map{
      node
      | pairs:
          Enum.map(pairs, fn {k, v} -> {expand_macro_body(k, env), expand_macro_body(v, env)} end)
    }
  end

  defp expand_macro_body(other, _env), do: other

  defp compile_quote(%List{elements: [%Identifier{name: :unquote}, expr]}, env) do
    macro_ffi(:to_ast, [expand_macro_body(expr, env)])
  end

  defp compile_quote(%List{elements: [%Identifier{name: :unquote} | _], meta: meta}, _env) do
    raise "unquote deve receber exatamente um parâmetro na linha #{line_of(meta)}"
  end

  defp compile_quote(
         %List{elements: [%Identifier{name: :"unquote-splicing"} | _], meta: meta},
         _env
       ) do
    raise "unquote-splicing inválido na linha #{line_of(meta)}"
  end

  defp compile_quote(%List{elements: elements, meta: meta}, env) do
    chunks = Enum.map(elements, &compile_quote_element(&1, env))
    macro_ffi(:build_list, [make_list(chunks), make_meta_node(meta)])
  end

  defp compile_quote(%Tuple{elements: elements, meta: meta}, env) do
    chunks = Enum.map(elements, &compile_quote_element(&1, env))
    macro_ffi(:build_tuple, [make_list(chunks), make_meta_node(meta)])
  end

  defp compile_quote(%AST.Map{pairs: pairs, meta: meta}, env) do
    compiled_pairs =
      Enum.map(pairs, fn {k, v} ->
        make_list([compile_quote(k, env), compile_quote(v, env)])
      end)

    macro_ffi(:build_map, [make_list(compiled_pairs), make_meta_node(meta)])
  end

  defp compile_quote(%Identifier{name: name}, _env) do
    macro_ffi(:identifier, [%Literal{type: :Key, value: name}])
  end

  defp compile_quote(%Literal{type: :Int, value: val}, _env) do
    macro_ffi(:int, [%Literal{type: :Int, value: val}])
  end

  defp compile_quote(%Literal{type: :Float, value: val}, _env) do
    macro_ffi(:float, [%Literal{type: :Float, value: val}])
  end

  defp compile_quote(%Literal{type: :Str, value: val}, _env) do
    macro_ffi(:str, [%Literal{type: :Str, value: val}])
  end

  defp compile_quote(%Literal{type: :Key, value: val}, _env) do
    macro_ffi(:key, [%Literal{type: :Key, value: val}])
  end

  defp compile_quote(%Literal{type: :Type, value: val}, _env) do
    macro_ffi(:type_literal, [%Literal{type: :Key, value: val}])
  end

  defp compile_quote(leaf, _env) do
    macro_ffi(:to_ast, [leaf])
  end

  defp compile_quote_element(
         %List{elements: [%Identifier{name: :"unquote-splicing"}, expr], meta: meta},
         env
       ) do
    macro_ffi(:splice_items, [expand_macro_body(expr, env), make_meta_node(meta)])
  end

  defp compile_quote_element(
         %List{elements: [%Identifier{name: :"unquote-splicing"} | _], meta: meta},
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
    case line_of(meta) do
      "?" -> raise message
      line -> raise "#{message} na linha #{line}"
    end
  end

  defp line_of(meta) when is_map(meta), do: Map.get(meta, :line, "?")
  defp line_of(_), do: "?"
end
