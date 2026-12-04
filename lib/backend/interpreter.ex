defmodule Backend.Interpreter do
  @moduledoc """
  Avalia a AST pós-expansão/anotação, inclusive corpos de macro e entradas do REPL.
  """

  @behaviour Core.Engine

  alias Backend.{Messages, Runtime}
  alias Core.AST
  alias Core.AST.{Identifier, List, Literal, Tuple}
  alias Midfield.Constants.{Language, Limits}

  @ffi_forms Language.ffi_forms()
  @ffi_arities Limits.ffi_arities()

  @impl true
  defdelegate with_expansion_cache(expand), to: Runtime

  @impl true
  def run(ast, env), do: Runtime.run(fn -> eval(ast, env) end)

  @impl true
  def eval(ast, env), do: Runtime.evaluate(env, &eval_root(ast, &1))

  defp eval_root(%AST.Module{body: forms}, env), do: eval_sequence(forms, env)
  defp eval_root(forms, env) when is_list(forms), do: eval_sequence(forms, env)
  defp eval_root(form, env), do: eval_node(form, env)

  defp eval_sequence(forms, env) do
    Enum.reduce(forms, {nil, env}, fn form, {_last_val, current_env} ->
      eval_node(form, current_env)
    end)
  end

  defp eval_node(%Literal{value: val}, env), do: {val, env}

  defp eval_node(%Identifier{module: module, name: name, meta: meta}, env),
    do: {Runtime.read(env, module, name, meta), env}

  defp eval_node(%Tuple{elements: elements}, env) do
    {vals, new_env} = Enum.map_reduce(elements, env, &eval_node/2)
    {:erlang.list_to_tuple(vals), new_env}
  end

  defp eval_node(%AST.Map{pairs: pairs}, env) do
    {evaluated_pairs, new_env} =
      Enum.map_reduce(pairs, env, fn {k, v}, current_env ->
        {val_k, env1} = eval_node(k, current_env)
        {val_v, env2} = eval_node(v, env1)
        {{val_k, val_v}, env2}
      end)

    {Map.new(evaluated_pairs), new_env}
  end

  defp eval_node(%List{elements: []}, env), do: {[], env}

  defp eval_node(%List{meta: %{previous_definition: name} = meta}, env),
    do: {Runtime.read(env, nil, name, meta), env}

  defp eval_node(%List{elements: [%Identifier{module: nil, name: name} | _]} = node, env),
    do: eval_form(name, node, env)

  defp eval_node(%List{elements: [head | args], meta: meta}, env),
    do: eval_call(head, args, env, meta)

  defp eval_node(other, env), do: {other, env}

  # -- Formas especiais da linguagem

  defp eval_form(
         :def,
         %List{elements: [_, %Identifier{module: nil, name: name}, expr], meta: meta},
         env
       ) do
    {val, env1} = eval_def_value(name, expr, env)
    Runtime.define(env1, name, Runtime.wrap_callable(val, meta[:function_signature]))
  end

  defp eval_form(:def, %List{meta: meta}, _env), do: raise(Messages.malformed_def(meta))

  defp eval_form(:fn, %List{elements: [_, %Tuple{} | _]} = node, env),
    do: {make_closure(node, env, nil), env}

  defp eval_form(:fn, _node, _env), do: raise(Messages.malformed_fn())

  defp eval_form(:let, %List{elements: [_, %Tuple{elements: bindings} | body]}, env) do
    let_env = eval_bindings(bindings, env)
    {result, _} = eval_sequence(body, let_env)
    {result, env}
  end

  defp eval_form(:let, _node, _env), do: raise(Messages.malformed_let())

  defp eval_form(:if, %List{elements: [_, cond_expr, then_expr, else_expr]}, env) do
    {cond_val, env1} = eval_node(cond_expr, env)

    if Runtime.truthy?(cond_val) do
      eval_node(then_expr, env1)
    else
      eval_node(else_expr, env1)
    end
  end

  defp eval_form(:if, _node, _env), do: raise(Messages.malformed_if())

  defp eval_form(:as, %List{elements: [_, expr, _annotation]}, env), do: eval_node(expr, env)

  defp eval_form(
         form,
         %List{
           elements: [_, %Literal{value: mod}, %Literal{value: fun}, %Literal{value: arity}],
           meta: meta
         },
         env
       )
       when form in @ffi_forms and is_atom(mod) and is_atom(fun) and arity in @ffi_arities do
    value =
      if form == :_ffi,
        do: Runtime.ffi(mod, fun, arity, meta),
        else: Runtime.unsafe_ffi(mod, fun, arity, meta)

    {value, env}
  end

  defp eval_form(form, _node, _env) when form in @ffi_forms,
    do: raise(Messages.malformed_ffi(form))

  defp eval_form(_name, %List{elements: [head | args], meta: meta}, env),
    do: eval_call(head, args, env, meta)

  defp eval_bindings([], env), do: env

  defp eval_bindings([target, expr | rest], env) do
    {value, next_env} = eval_node(expr, env)

    case bind_pattern(target, value, next_env.vars) do
      {:ok, vars} -> eval_bindings(rest, %{next_env | vars: vars})
      :error -> raise MatchError, term: value
    end
  end

  defp eval_bindings(_, _env), do: raise(Messages.malformed_let_pairs())

  defp bind_pattern(%Identifier{module: nil, name: :_}, _value, vars), do: {:ok, vars}

  defp bind_pattern(%Identifier{module: nil, name: name}, value, vars),
    do: {:ok, Map.put(vars, name, value)}

  defp bind_pattern(%Tuple{elements: elements}, value, vars)
       when is_tuple(value) and tuple_size(value) == length(elements),
       do: bind_tuple(elements, value, 0, vars)

  defp bind_pattern(%AST.Map{pairs: pairs}, value, vars) when is_map(value) do
    Enum.reduce_while(pairs, {:ok, vars}, fn {%Literal{value: key}, child}, {:ok, vars} ->
      with {:ok, field} <- Map.fetch(value, key),
           {:ok, vars} <- bind_pattern(child, field, vars) do
        {:cont, {:ok, vars}}
      else
        :error -> {:halt, :error}
      end
    end)
  end

  defp bind_pattern(_, _, _), do: :error

  defp bind_tuple([], _value, _index, vars), do: {:ok, vars}

  defp bind_tuple([child | rest], value, index, vars) do
    with {:ok, vars} <- bind_pattern(child, elem(value, index), vars) do
      bind_tuple(rest, value, index + 1, vars)
    end
  end

  # -- Chamadas de função

  defp eval_call(head, args, env, meta) do
    {callee, env1} = eval_node(head, env)
    {evaluated_args, env2} = Enum.map_reduce(args, env1, &eval_node/2)

    result =
      case meta[:result_type] do
        {:Fn, params, result} ->
          Runtime.invoke(callee, evaluated_args, meta, %{args: params, result: result})

        _ ->
          Runtime.apply_callee(callee, evaluated_args, meta)
      end

    {result, env2}
  end

  defp eval_def_value(
         name,
         %List{elements: [%Identifier{module: nil, name: :fn}, %Tuple{} | _]} = node,
         env
       ),
       do: {make_closure(node, env, name), env}

  defp eval_def_value(_name, expr, env), do: eval_node(expr, env)

  defp make_closure(node, env, name) do
    {signature, body} = function_body(node)

    if name do
      recursive_closure(body, env, name, signature)
    else
      Runtime.wrap_callable(fn args -> body.(args, env) end, signature)
    end
  end

  defp recursive_closure(body, env, name, signature) do
    callable = fn args ->
      self = recursive_closure(body, env, name, signature)
      body.(args, %{env | vars: Map.put(env.vars, name, self)})
    end

    Runtime.wrap_callable(callable, signature)
  end

  defp function_body(%List{meta: %{overload_variants: variants}}) do
    variants = Enum.map(variants, &function_body/1)
    signatures = Enum.map(variants, &elem(&1, 0))
    signature = Map.put(hd(signatures), :overloads, signatures)

    body = fn args, env ->
      candidates = Enum.map(variants, fn {contract, body} -> {contract, &body.(&1, env)} end)
      Runtime.dispatch_overload(candidates, args)
    end

    {signature, body}
  end

  defp function_body(%List{
         elements: [_, %Tuple{elements: params, meta: tmeta} | body],
         meta: meta
       }) do
    param_names = Enum.map(params, & &1.name)
    arity = length(param_names)
    variadic_fixed = tmeta[:variadic]

    callable = fn call_args, env ->
      arguments = Runtime.function_arguments(call_args, arity, variadic_fixed)
      vars = Enum.zip_reduce(param_names, arguments, env.vars, &Map.put(&3, &1, &2))
      {result, _} = eval_sequence(body, %{env | vars: vars})
      result
    end

    {meta[:inferred_signature], callable}
  end
end
