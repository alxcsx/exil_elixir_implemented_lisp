defmodule Backend.Runtime do
  @moduledoc "Chamadas, valores função, guardas e adaptação da fronteira externa."
  alias Core.AST.{Identifier, Literal}
  alias Core.RuntimeEnv
  alias Core.RuntimeEnv.DeferredDefinition

  alias Core.Type
  alias Core.Type.FunctionValue

  @expansion_cache {__MODULE__, :expansion_cache}
  @linked_definitions {__MODULE__, :linked_definitions}

  # Apenas identificadores marcados pelo verificador consultam este vínculo
  # de módulo. Variáveis e definições ordinárias mantêm o ambiente léxico.
  def with_linked_definitions(env, evaluate) do
    if Process.get(@linked_definitions) do
      evaluate.()
    else
      Process.put(@linked_definitions, env.defs)

      try do
        evaluate.()
      after
        Process.delete(@linked_definitions)
      end
    end
  end

  def lookup_identifier(%Identifier{meta: %{forward_definition: key}}, env) do
    case Map.fetch(env.defs, key) do
      {:ok, _} = found -> found
      :error -> Map.fetch(Process.get(@linked_definitions, %{}), key)
    end
  end

  def lookup_identifier(%Identifier{name: name}, env), do: get_var_value(env, name)

  defp get_var_value(env, name), do: RuntimeEnv.fetch_var(env, name)

  def define(env1, name, value) do
    new_env = RuntimeEnv.put_def(env1, name, value)

    if linked = Process.get(@linked_definitions) do
      Process.put(@linked_definitions, Map.put(linked, {env1.current_module, name}, value))
    end

    {value, new_env}
  end

  def function_arguments(call_args, arity, variadic_fixed) do
    case variadic_fixed do
      nil ->
        if length(call_args) != arity do
          raise "aridade incorreta: esperado #{arity}, recebido #{length(call_args)}"
        end

        call_args

      fixed_count ->
        if length(call_args) < fixed_count do
          raise "aridade incorreta: esperado ao menos #{fixed_count}, recebido #{length(call_args)}"
        end

        {fixed, rest} = Enum.split(call_args, fixed_count)
        fixed ++ [rest]
    end
  end

  def undefined_variable(name, meta) do
    line = if is_map(meta), do: Map.get(meta, :line, "?"), else: "?"
    raise "variável não definida: #{name} na linha #{line}"
  end

  def read(env, name, meta) do
    case lookup_identifier(%Identifier{name: name, meta: meta}, env) do
      {:ok, %DeferredDefinition{} = deferred} -> eval_deferred(deferred)
      {:ok, value} -> value
      :error -> undefined_variable(name, meta)
    end
  end

  def invoke(callee, args, meta, signature) do
    wrap_callable(apply_callee(callee, args, meta), signature)
  end

  def dispatch_overload(variants, args) do
    {_, callable} =
      Enum.find(variants, hd(variants), fn {signature, _} ->
        params = Enum.map(signature.args, &boundary_type(&1, signature))
        runtime_arguments?(args, params)
      end)

    apply_callee(callable, args, %{})
  end

  @doc false
  def with_expansion_cache(expand) do
    previous = Process.put(@expansion_cache, %{})

    try do
      expand.()
    after
      if previous,
        do: Process.put(@expansion_cache, previous),
        else: Process.delete(@expansion_cache)
    end
  end

  defp eval_deferred(%DeferredDefinition{id: id, form: form, env: env}) do
    case Map.fetch(Process.get(@expansion_cache, %{}), id) do
      {:ok, value} ->
        value

      :error ->
        {value, _} = Backend.Compiler.eval(form, env)
        Process.put(@expansion_cache, Map.put(Process.get(@expansion_cache, %{}), id, value))
        value
    end
  end

  def ffi(mod, fun, arity, meta), do: guard_foreign(unsafe_ffi(mod, fun, arity, meta))

  def unsafe_ffi(mod, fun, arity, meta) do
    signature =
      meta[:ffi_signature] || %{args: List.duplicate(:Unknown, arity), result: :Unknown}

    raw = raw_ffi(mod, fun, arity)
    signatures = boundary_signatures(signature)

    %FunctionValue{
      callable: raw,
      signature: Map.put(hd(signatures), :overloads, signatures),
      host: {mod, fun, arity, raw, meta[:ffi_name]}
    }
  end

  @doc false
  def panic(message) when is_binary(message), do: raise(message)

  @doc false
  def guard_foreign(%FunctionValue{host: {mod, fun, arity, raw, name}, signature: signature}) do
    name = name || "#{mod}:#{fun}"
    signatures = Map.get(signature, :overloads, [signature])

    ffi_fn = fn args ->
      check_ffi_arity(args, mod, fun, arity, :_ffi)
      args = Enum.map(args, &external_argument(&1, mod))

      selected =
        Enum.find(signatures, fn sig ->
          Enum.zip(args, sig.args)
          |> Enum.all?(fn {value, type} -> runtime_test?(value, boundary_type(type, sig)) end)
        end) || hd(signatures)

      converted =
        Enum.zip(args, selected.args)
        |> Enum.map(fn {value, type} ->
          type = boundary_type(type, selected)
          assert_boundary(value, type, name)

          if mod == Core.Type and fun == :of_value,
            do: value,
            else: boundary_argument(value, type, name)
        end)

      boundary_result(raw.(converted), boundary_type(selected.result, selected), name)
    end

    signature = Map.put(hd(signatures), :overloads, signatures)
    %FunctionValue{callable: ffi_fn, signature: signature}
  end

  def guard_foreign(_value), do: raise("a fronteira exige uma função externa")

  defp raw_ffi(mod, fun, arity) do
    fn args ->
      check_ffi_arity(args, mod, fun, arity, :_unsafe_ffi)
      apply(mod, fun, args)
    end
  end

  defp check_ffi_arity(args, mod, fun, arity, form) do
    if length(args) != arity do
      raise "aridade incorreta para #{form} #{mod}:#{fun}: esperado #{arity}, recebido #{length(args)}"
    end
  end

  defp external_argument(value, mod) when mod in [Core.AST, Midfield.Macros.TypeCase], do: value
  defp external_argument(value, _mod), do: unwrap_literal(value)

  defp boundary_signatures({:Intersection, members}),
    do: Enum.flat_map(members, &boundary_signatures/1)

  defp boundary_signatures({:Fn, args, result}), do: [%{args: args, result: result}]
  defp boundary_signatures(%{args: _, result: _} = signature), do: [signature]

  def boundary_type(type, signature) do
    substitutions =
      Map.new(Map.get(signature, :type_vars, []), fn var ->
        {var, Map.get(Map.get(signature, :bounds, %{}), var, :Unknown)}
      end)

    Type.substitute(type, substitutions)
  end

  @doc false
  def invoke_narrowed(value, args, source, line) do
    args = :erlang.tuple_to_list(args)
    {required, _} = narrowing_source_signature(value, source, length(args))
    site = {:conversion, line}
    checked = Enum.zip_with(args, required, &boundary_result(&1, &2, site))
    check_source_overloads(value, checked, site)

    case value do
      %FunctionValue{} -> apply_callee(value, checked, %{})
      native -> apply(native, checked)
    end
  end

  @doc false
  def map_narrowed(values, callback),
    do: Enum.map(values, &apply_callee(callback, [&1], %{}))

  @doc false
  def conversion_message(value, type, line),
    do:
      "erro de conversão na linha #{line}: esperado #{Type.format(type)}, recebido #{inspect(value)}"

  def runtime_arguments?(args, params) do
    length(args) == length(params) and
      Enum.all?(Enum.zip(args, params), fn {arg, expected} -> runtime_test?(arg, expected) end)
  end

  defp check_source_overloads(
         %FunctionValue{signature: %{overloads: [_, _ | _] = variants}},
         args,
         site
       ) do
    types =
      Enum.map(variants, fn signature ->
        {:Fn, Enum.map(signature.args, &boundary_type(&1, signature)),
         boundary_type(signature.result, signature)}
      end)

    unless Enum.any?(types, fn {:Fn, params, _} -> runtime_arguments?(args, params) end),
      do: boundary_error(args, {:Intersection, types}, site)
  end

  defp check_source_overloads(_value, _args, _site), do: :ok

  defp narrowing_source_signature(%FunctionValue{signature: %{overloads: [_, _ | _]}}, _, arity),
    do: {Elixir.List.duplicate(:Dynamic, arity), :Dynamic}

  defp narrowing_source_signature(%FunctionValue{signature: signature}, _, arity) do
    %{args: args, result: result} = signature
    args = Map.get(signature, :runtime_args, args)
    args = Enum.map(args, &boundary_type(&1, signature))

    args =
      case signature[:variadic_fixed] do
        nil ->
          args

        fixed ->
          {prefix, [{:List, element}]} = Enum.split(args, fixed)
          prefix ++ Elixir.List.duplicate(element, arity - fixed)
      end

    {args, boundary_type(result, signature)}
  end

  defp narrowing_source_signature(_, {:Fn, args, result}, _), do: {args, result}

  defp narrowing_source_signature(_, _source, arity),
    do: {Elixir.List.duplicate(:Dynamic, arity), :Dynamic}

  defp assert_narrowing_arity(values, args, target, site) do
    if length(values) != length(args), do: boundary_error(values, target, site)
  end

  defp boundary_error(value, type, {:conversion, line}),
    do: raise(conversion_message(value, type, line))

  defp boundary_error(value, type, name),
    do:
      raise(
        "erro de fronteira em #{name}: esperado #{Type.format(type)}, recebido #{inspect(value)}"
      )

  defp assert_boundary(value, type, name) do
    unless runtime_test?(value, type) do
      boundary_error(value, type, name)
    end

    value
  end

  # Só se chega aqui com um descritor descoberto em execução a partir
  # da assinatura da função original. Para tipos conhecidos o checker gera a fn.
  defp boundary_result(value, {:Fn, args, result} = type, {:conversion, line} = site) do
    assert_boundary(value, type, site)

    callable = fn values ->
      assert_narrowing_arity(values, args, type, site)
      checked = Enum.zip_with(values, args, &boundary_result(&1, &2, site))
      returned = invoke_narrowed(value, Elixir.List.to_tuple(checked), :Dynamic, line)
      boundary_result(returned, result, site)
    end

    %FunctionValue{callable: callable, signature: %{args: args, result: result}}
  end

  defp boundary_result(value, {:Intersection, members} = type, {:conversion, _} = site) do
    assert_boundary(value, type, site)

    if Enum.all?(members, &match?({:Fn, _, _}, &1)) do
      {:Fn, args, _} = hd(members)

      callable = fn args ->
        selected = Enum.find(members, fn {:Fn, params, _} -> runtime_arguments?(args, params) end)
        if is_nil(selected), do: boundary_error(args, type, site)
        wrapped = boundary_result(value, selected, site)
        apply_callee(wrapped, args, %{})
      end

      %FunctionValue{callable: callable, signature: %{args: args, result: :Unknown}}
    else
      Enum.reduce(members, value, &boundary_result(&2, &1, site))
    end
  end

  defp boundary_result(value, {:Fn, args, result} = type, name) when is_function(value) do
    assert_boundary(value, type, name)

    callable = fn values ->
      Enum.zip(values, args)
      |> Enum.each(fn {v, expected} -> assert_boundary(v, expected, name) end)

      converted =
        Enum.zip(values, args)
        |> Enum.map(fn {v, expected} -> boundary_argument(v, expected, name) end)

      boundary_result(apply(value, converted), result, name)
    end

    %FunctionValue{callable: callable, signature: %{args: args, result: result}}
  end

  defp boundary_result(value, {:Union, types} = type, name) do
    assert_boundary(value, type, name)
    boundary_result(value, matching_boundary_type(value, types), name)
  end

  defp boundary_result(value, {:List, element} = type, name) when is_list(value) do
    assert_boundary(value, type, name)
    Enum.map(value, &boundary_result(&1, element, name))
  end

  defp boundary_result(value, {:Tuple, elements} = type, name) when is_tuple(value) do
    assert_boundary(value, type, name)

    value
    |> :erlang.tuple_to_list()
    |> Enum.zip(elements)
    |> Enum.map(fn {v, t} -> boundary_result(v, t, name) end)
    |> Elixir.List.to_tuple()
  end

  defp boundary_result(value, {:Map, fields} = type, name) when is_map(value) do
    assert_boundary(value, type, name)

    Enum.reduce(fields, value, fn {key, t}, acc ->
      Map.update!(acc, key, &boundary_result(&1, t, name))
    end)
  end

  defp boundary_result(value, {:Rec, _, _} = type, name),
    do: boundary_result(value, Type.unfold(type), name)

  defp boundary_result(value, type, name), do: assert_boundary(value, type, name)

  defp boundary_argument(value, {:Rec, _, _} = type, name),
    do: boundary_argument(value, Type.unfold(type), name)

  defp boundary_argument(value, {:Union, types} = type, name) do
    assert_boundary(value, type, name)
    boundary_argument(value, matching_boundary_type(value, types), name)
  end

  defp boundary_argument(%FunctionValue{} = value, {:Fn, _, _} = type, name),
    do: external_function(value, type, name)

  defp boundary_argument(value, {:List, element}, name) when is_list(value),
    do: Enum.map(value, &boundary_argument(&1, element, name))

  defp boundary_argument(value, {:Tuple, elements}, name) when is_tuple(value) do
    value
    |> :erlang.tuple_to_list()
    |> Enum.zip(elements)
    |> Enum.map(fn {v, t} -> boundary_argument(v, t, name) end)
    |> Elixir.List.to_tuple()
  end

  defp boundary_argument(value, {:Map, fields}, name) when is_map(value) do
    Enum.reduce(fields, value, fn {key, t}, acc ->
      Map.update!(acc, key, &boundary_argument(&1, t, name))
    end)
  end

  defp boundary_argument(value, _, _), do: value

  defp matching_boundary_type(value, types) do
    types
    |> Enum.filter(&runtime_test?(value, &1))
    |> Enum.reduce(fn type, best ->
      if best == :Dynamic or Type.subtype?(type, best), do: type, else: best
    end)
  end

  defp external_function(value, {:Fn, args, result}, name) do
    callback = fn values ->
      converted =
        Enum.zip(values, args) |> Enum.map(fn {v, type} -> boundary_result(v, type, name) end)

      returned = apply_callee(value, converted, %{})
      assert_boundary(returned, result, name)

      boundary_argument(returned, result, name)
    end

    native_function(length(args), callback)
  end

  defp external_function(value, _, name) do
    %{args: args, result: result} = value.signature
    external_function(value, {:Fn, args, result}, name)
  end

  for arity <- 0..254 do
    args = Macro.generate_arguments(arity, __MODULE__)

    defp native_function(unquote(arity), callback) do
      fn unquote_splicing(args) -> callback.([unquote_splicing(args)]) end
    end
  end

  def runtime_test?(_value, :Dynamic), do: true

  def runtime_test?(value, {:Union, types}), do: Enum.any?(types, &runtime_test?(value, &1))

  def runtime_test?(value, {:Intersection, types}),
    do: Enum.all?(types, &runtime_test?(value, &1))

  def runtime_test?(%FunctionValue{signature: %{args: args} = signature}, {:Fn, expected, _}) do
    case signature[:variadic_fixed] do
      nil -> length(args) == length(expected)
      fixed -> length(expected) >= fixed
    end
  end

  def runtime_test?(value, {:Fn, args, _}) when is_function(value),
    do: is_function(value, length(args))

  def runtime_test?(values, {:List, element}) when is_list(values),
    do: Enum.all?(values, &runtime_test?(&1, element))

  def runtime_test?(values, {:Tuple, elements}) when is_tuple(values),
    do:
      tuple_size(values) == length(elements) and
        Enum.all?(Enum.zip(:erlang.tuple_to_list(values), elements), fn {v, t} ->
          runtime_test?(v, t)
        end)

  def runtime_test?(%FunctionValue{}, {:Map, _}), do: false

  def runtime_test?(value, {:Map, fields}) when is_map(value),
    do:
      Enum.all?(fields, fn {key, type} ->
        case Map.fetch(value, key) do
          {:ok, field} -> runtime_test?(field, type)
          :error -> false
        end
      end)

  def runtime_test?(value, {:Rec, _, _} = pattern),
    do: runtime_test?(value, Type.unfold(pattern))

  def runtime_test?(value, pattern), do: Type.subtype?(Type.of_value(value), pattern)

  def signature_from_type({:Fn, args, result}), do: %{args: args, result: result}
  def signature_from_type(_), do: nil

  def wrap_callable(%FunctionValue{} = value, _signature), do: value

  def wrap_callable(value, %{args: _, result: _} = signature) when is_function(value),
    do: %FunctionValue{callable: value, signature: signature}

  def wrap_callable(value, _signature), do: value

  def apply_callee(%FunctionValue{callable: callable}, args, meta),
    do: apply_callee(callable, args, meta)

  def apply_callee(callee, evaluated_args, meta) when is_function(callee) do
    cond do
      :erlang.is_function(callee, 1) ->
        callee.(evaluated_args)

      :erlang.is_function(callee, length(evaluated_args)) ->
        apply(callee, evaluated_args)

      true ->
        {:arity, actual_arity} = :erlang.fun_info(callee, :arity)
        line = if is_map(meta), do: Map.get(meta, :line, "?"), else: "?"

        raise "aridade incorreta na linha #{line}: esperado #{actual_arity}, recebido #{length(evaluated_args)}"
    end
  end

  def apply_callee(callee, _args, meta) do
    line = if is_map(meta), do: Map.get(meta, :line, "?"), else: "?"
    raise "não é uma função chamável na linha #{line}: #{inspect(callee)}"
  end

  defp unwrap_literal(%Literal{value: val}), do: val
  defp unwrap_literal(val), do: val

  def truthy?(%Literal{type: :Key, value: val}), do: truthy?(val)
  def truthy?(val), do: val not in [false, nil]
end
