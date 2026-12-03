defmodule Backend.Emitter do
  @moduledoc """
  **Qual é a entrada?** Um módulo Exil com suas formas e anotações de tipo.

  **Como representa a execução?** Emite `init/1`, expressões Erlang e chamadas auxiliares de `Backend.Runtime`.
  """
  alias Core.AST
  alias Core.AST.{Identifier, List, Literal, Tuple}
  alias Midfield.Constants.{Language, Limits}

  @ffi_forms Language.ffi_forms()
  @ffi_arities Limits.ffi_arities()

  def forms(%AST.Module{body: body, meta: meta}, module, opts \\ []) do
    file = meta[:file] || "exil"
    annotation = line(meta)
    initial = variable(0)
    {expressions, _} = module_body(body, initial, 1)

    expressions =
      if Keyword.get(opts, :scoped, false) do
        callback = {:fun, annotation, {:clauses, [{:clause, annotation, [], [], expressions}]}}
        [runtime(:with_linked_definitions, [initial, callback], annotation)]
      else
        expressions
      end

    clause = {:clause, annotation, [initial], [], expressions}

    [
      {:attribute, annotation, :file, {String.to_charlist(file), 1}},
      {:attribute, annotation, :module, module},
      {:attribute, annotation, :export, [init: 1]},
      {:function, annotation, :init, 1, [clause]}
    ]
  end

  defp module_body([], env, next), do: {[tuple([literal(nil), env], 1)], next}

  defp module_body([form | rest], env, next) do
    {expression, next} = top_level(form, env, next)

    case rest do
      [] ->
        {[expression], next}

      _ ->
        following_env = variable(next)
        pattern = tuple([{:var, 1, :_}, following_env], 1)
        {remaining, next} = module_body(rest, following_env, next + 1)
        {[{:match, 1, pattern, expression} | remaining], next}
    end
  end

  defp top_level(
         %List{
           elements: [
             %Identifier{module: nil, name: :def},
             %Identifier{module: nil, name: name},
             value
           ],
           meta: meta
         },
         env,
         next
       ) do
    annotation = line(meta)
    {value, next} = function_or_expression(value, name, env, %{}, next)
    wrapped = runtime(:wrap_callable, [value, literal(meta[:function_signature])], annotation)
    {runtime(:define, [env, literal(name), wrapped], annotation), next}
  end

  defp top_level(form, env, next) do
    {value, next} = expression(form, env, %{}, next)
    {tuple([value, env], line(form)), next}
  end

  defp expression(
         %Identifier{module: module, name: name, meta: meta} = identifier,
         env,
         locals,
         next
       ) do
    annotation = line(meta)

    value =
      case Map.fetch(locals, Identifier.key(identifier)) do
        {:ok, value} ->
          value

        :error ->
          lookup = Map.take(meta, [:line, :forward_definition])
          runtime(:read, [env, literal(module), literal(name), literal(lookup)], annotation)
      end

    {value, next}
  end

  defp expression(%Literal{value: value, meta: meta}, _env, _locals, next),
    do: {literal(value, line(meta)), next}

  defp expression(%Tuple{elements: elements, meta: meta}, env, locals, next) do
    {elements, next} = expressions(elements, env, locals, next)
    {tuple(elements, line(meta)), next}
  end

  defp expression(%AST.Map{pairs: pairs, meta: meta}, env, locals, next) do
    annotation = line(meta)

    {fields, next} =
      Enum.map_reduce(pairs, next, fn {key, value}, counter ->
        {key, counter} = expression(key, env, locals, counter)
        {value, counter} = expression(value, env, locals, counter)
        {{:map_field_assoc, annotation, key, value}, counter}
      end)

    {{:map, annotation, fields}, next}
  end

  defp expression(%List{elements: []}, _env, _locals, next), do: {{nil, 1}, next}

  defp expression(
         %List{elements: [%Identifier{module: nil, name: :if}, condition, yes, no], meta: meta},
         env,
         locals,
         next
       ) do
    annotation = line(meta)
    {[condition, yes, no], next} = expressions([condition, yes, no], env, locals, next)
    condition = runtime(:truthy?, [condition], annotation)
    clauses = [branch(true, yes, annotation), branch(false, no, annotation)]
    {{:case, annotation, condition, clauses}, next}
  end

  defp expression(
         %List{
           elements: [%Identifier{module: nil, name: :let}, %Tuple{elements: bindings} | body],
           meta: meta
         },
         env,
         locals,
         next
       ) do
    {assignments, {locals, next}} =
      bindings
      |> Enum.chunk_every(2)
      |> Enum.map_reduce({locals, next}, fn [%Identifier{module: nil, name: name}, value],
                                            {scope, counter} ->
        {value, counter} = expression(value, env, scope, counter)
        name_var = variable(counter)
        assignment = {:match, line(meta), name_var, value}
        {assignment, {Map.put(scope, name, name_var), counter + 1}}
      end)

    {body, next} = expressions(body, env, locals, next)
    {{:block, line(meta), assignments ++ sequence(body)}, next}
  end

  defp expression(
         %List{elements: [%Identifier{module: nil, name: :fn} | _]} = value,
         env,
         locals,
         next
       ),
       do: function_or_expression(value, nil, env, locals, next)

  defp expression(
         %List{
           elements: [
             %Identifier{module: nil, name: form},
             %Literal{value: mod},
             %Literal{value: fun},
             %Literal{value: arity}
           ],
           meta: meta
         },
         _env,
         _locals,
         next
       )
       when form in @ffi_forms and is_atom(mod) and is_atom(fun) and arity in @ffi_arities do
    options = Map.take(meta, [:ffi_signature, :ffi_name])
    args = Enum.map([mod, fun, arity, options], &literal/1)
    {runtime(if(form == :_ffi, do: :ffi, else: :unsafe_ffi), args, line(meta)), next}
  end

  defp expression(
         %List{meta: %{previous_definition: name} = meta},
         env,
         _locals,
         next
       ) do
    annotation = line(meta)
    lookup = Map.take(meta, [:line, :forward_definition])
    {runtime(:read, [env, literal(nil), literal(name), literal(lookup)], annotation), next}
  end

  defp expression(%List{elements: [head | args], meta: meta}, env, locals, next) do
    annotation = line(meta)
    {[callee | args], next} = expressions([head | args], env, locals, next)
    arguments = [callee, list(args, annotation), literal(Map.take(meta, [:line]))]

    call =
      case Backend.Runtime.signature_from_type(meta[:result_type]) do
        nil -> runtime(:apply_callee, arguments, annotation)
        signature -> runtime(:invoke, arguments ++ [literal(signature)], annotation)
      end

    {call, next}
  end

  defp expression(other, _env, _locals, next), do: {literal(other), next}

  defp expressions(forms, env, locals, next),
    do: Enum.map_reduce(forms, next, &expression(&1, env, locals, &2))

  defp function_or_expression(
         %List{meta: %{overload_variants: variants} = meta},
         name,
         env,
         locals,
         next
       ) do
    annotation = line(meta)
    signatures = Enum.map(variants, & &1.meta.inferred_signature)
    signature = Map.put(hd(signatures), :overloads, signatures)
    self = variable(next)
    args = variable(next + 1)
    locals = recursive_binding(locals, name, self, signature, annotation)

    {candidates, next} =
      Enum.zip(variants, signatures)
      |> Enum.map_reduce(next + 2, fn {variant, candidate}, counter ->
        {value, counter} = function_or_expression(variant, nil, env, locals, counter)
        {tuple([literal(candidate), value], annotation), counter}
      end)

    dispatch = runtime(:dispatch_overload, [list(candidates, annotation), args], annotation)
    callable = function(self, [args], [dispatch], name, annotation)
    {runtime(:wrap_callable, [callable, literal(signature)], annotation), next}
  end

  defp function_or_expression(
         %List{
           elements: [
             %Identifier{module: nil, name: :fn},
             %Tuple{elements: params, meta: tuple_meta} | body
           ],
           meta: meta
         },
         name,
         env,
         locals,
         next
       ) do
    annotation = line(meta)
    signature = meta[:inferred_signature]
    self = variable(next)
    args = variable(next + 1)
    locals = recursive_binding(locals, name, self, signature, annotation)

    {variables, {locals, next}} =
      Enum.map_reduce(params, {locals, next + 2}, fn %Identifier{module: nil, name: param},
                                                     {scope, counter} ->
        var = variable(counter)
        {var, {Map.put(scope, param, var), counter + 1}}
      end)

    arity = length(params)

    checked =
      runtime(
        :function_arguments,
        [args, literal(arity), literal(tuple_meta[:variadic])],
        annotation
      )

    bind = {:match, annotation, list(variables, annotation), checked}
    {body, next} = expressions(body, env, locals, next)
    callable = function(self, [args], [bind | sequence(body)], name, annotation)
    {runtime(:wrap_callable, [callable, literal(signature)], annotation), next}
  end

  defp function_or_expression(value, _name, env, locals, next),
    do: expression(value, env, locals, next)

  defp recursive_binding(locals, nil, _self, _signature, _annotation), do: locals

  defp recursive_binding(locals, name, self, signature, annotation),
    do: Map.put(locals, name, runtime(:wrap_callable, [self, literal(signature)], annotation))

  defp function(self, args, body, name, annotation) do
    clause = {:clause, annotation, args, [], body}

    if is_nil(name) do
      {:fun, annotation, {:clauses, [clause]}}
    else
      {:var, _, self_name} = self
      {:named_fun, annotation, self_name, [clause]}
    end
  end

  defp branch(value, expression, annotation),
    do: {:clause, annotation, [literal(value, annotation)], [], [expression]}

  defp runtime(function, args, annotation) do
    target =
      {:remote, annotation, literal(Backend.Runtime, annotation), literal(function, annotation)}

    {:call, annotation, target, args}
  end

  defp tuple(elements, annotation), do: {:tuple, annotation, elements}

  defp list(elements, annotation),
    do: Enum.reduce(Enum.reverse(elements), {nil, annotation}, &{:cons, annotation, &1, &2})

  defp sequence([]), do: [literal(nil)]

  defp sequence(body) do
    {prefix, [result]} = Enum.split(body, -1)

    Enum.map(prefix, fn expression ->
      {:match, 1, {:var, 1, :_}, expression}
    end) ++ [result]
  end

  defp variable(index), do: {:var, 1, String.to_atom("_V#{index}")}
  defp literal(value, annotation \\ 1), do: :erl_parse.abstract(value, annotation)
  defp line(%{line: value}) when is_integer(value), do: max(value, 1)
  defp line(%{meta: meta}), do: line(meta)
  defp line(_), do: 1
end
