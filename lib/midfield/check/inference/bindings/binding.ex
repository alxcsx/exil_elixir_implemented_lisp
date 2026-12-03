defmodule Midfield.Check.Inference.Bindings.Binding do
  @moduledoc """
  **Onde procura um tipo?** Nas anotações do nó, nos vínculos do ambiente ou na inferência da forma.

  **Quando cria novas variáveis?** Ao instanciar um esquema generalizado ou os parâmetros de uma assinatura genérica.
  """

  import Midfield.Diagnostics.Diagnostic, only: [error: 2]

  alias Core.{AST, Env, Infer, Type}
  alias Core.AST.{Identifier, List, Tuple}
  alias Midfield.Check.Annotations.TypeParser
  alias Midfield.Check.Inference.Bindings.{Ffi, Inference}
  alias Midfield.Constants.{Bindings, Language}

  @ffi_forms Language.ffi_forms()

  def bind_fn_params(%Tuple{elements: params, meta: tuple_meta}, env) do
    case tuple_meta[:variadic] do
      nil ->
        bind_param_types(
          params,
          Elixir.List.duplicate(Bindings.unknown_binding(), length(params)),
          env
        )

      fixed_count ->
        bindings =
          Elixir.List.duplicate(Bindings.unknown_binding(), fixed_count) ++
            [%{type: {:List, :Unknown}, arity: :unknown}]

        bind_param_types(params, bindings, env)
    end
  end

  def bind_fn_params(%Tuple{elements: params, meta: tuple_meta}, env, types) do
    if tuple_meta[:variadic] do
      {:error, "spec de função variádica ainda não é suportada"}
    else
      bindings = Enum.map(types, &%{type: &1, arity: arity_for_type(&1)})
      bind_param_types(params, bindings, env)
    end
  end

  def bind_param_types(params, bindings, env) do
    params
    |> Enum.zip(bindings)
    |> Enum.reduce_while({:ok, env}, fn
      {%Identifier{} = name, binding}, {:ok, current_env} ->
        Infer.name_parameter(binding.type, name.name)

        case bind_name(name, current_env, binding) do
          {:ok, next_env} -> {:cont, {:ok, next_env}}
          {:error, _} = error -> {:halt, error}
        end

      {non_id, _binding}, _acc ->
        meta = if is_struct(non_id) and is_map(non_id.meta), do: non_id.meta, else: %{}
        {:halt, error("parâmetros devem ser identificadores", meta)}
    end)
  end

  def bind_name(%Identifier{module: nil, name: name, meta: meta}, env, binding) do
    cond do
      name in Language.reserved_names() ->
        error("identificador reservado #{name}", meta)

      Map.has_key?(env.vars, name) ->
        error("declaração duplicada de #{name}", meta)

      Env.has_type?(env, name) ->
        error("nome de variável coincide com tipo: #{name}", meta)

      true ->
        {:ok, Env.put_var(env, name, binding)}
    end
  end

  def bind_name(%Identifier{meta: meta}, _env, _binding),
    do: error("vínculo local exige um nome sem módulo", meta)

  def binding_for(%List{meta: %{result_type: type}}, _env),
    do: %{type: type, arity: arity_for_type(type)}

  def binding_for(
        %List{
          elements: [%Identifier{module: nil, name: :fn} | _],
          meta: %{inferred_signature: signature}
        },
        _env
      ),
      do: fn_signature_binding(signature)

  def binding_for(
        %List{elements: [%Identifier{module: nil, name: :fn}, %Tuple{} = tup | body]},
        env
      ),
      do: Inference.fn_binding(tup, body, env)

  def binding_for(
        %List{
          elements: [%Identifier{module: nil, name: :let}, %Tuple{elements: bindings} | body]
        },
        env
      ),
      do: Inference.let_binding(bindings, body, env)

  def binding_for(
        %List{elements: [%Identifier{module: nil, name: :if}, _condition, yes, no], meta: meta},
        env
      )
      when not is_map_key(meta, :result_type),
      do: Inference.if_binding(yes, no, env)

  def binding_for(%List{elements: [%Identifier{module: nil, name: name} | _]} = node, _env)
      when name in @ffi_forms,
      do: Ffi.ffi_binding(node)

  def binding_for(%List{elements: [%Identifier{module: nil, name: :"<:"}, type1, type2]}, env),
    do: Inference.subtype_binding(type1, type2, env)

  def binding_for(
        %List{elements: [%Identifier{module: nil, name: :as}, _, annotation]},
        env
      ) do
    case TypeParser.parse_type(annotation, env) do
      {:ok, type} -> %{type: type, arity: arity_for_type(type)}
      {:error, _} -> Bindings.unknown_binding()
    end
  end

  def binding_for(%List{meta: %{checked_binding: binding}}, _env), do: binding

  def binding_for(
        %List{elements: [%Identifier{} = head, %Identifier{module: nil, name: name}]},
        env
      ) do
    if Env.get_var(env, head) == :previous,
      do: Map.get(env.prev_bindings, {:var, name}, Bindings.unknown_binding()),
      else: Bindings.unknown_binding()
  end

  def binding_for(%AST.Literal{type: :Key, value: value}, _env),
    do: %{type: {:Symbol, value}, arity: :unknown}

  def binding_for(%AST.Literal{type: :Type}, _env),
    do: Bindings.unknown_binding()

  def binding_for(%AST.Literal{type: type}, _env) when type in [:Int, :Float, :Str],
    do: %{type: type, arity: :unknown}

  def binding_for(%Tuple{elements: elements}, env),
    do: %{type: {:Tuple, Enum.map(elements, &tuple_element_type(&1, env))}, arity: :unknown}

  def binding_for(%AST.Map{pairs: pairs}, env),
    do: Inference.map_binding(pairs, env)

  def binding_for(%Identifier{meta: %{checked_binding: binding}}, _env), do: binding

  def binding_for(%Identifier{} = identifier, env), do: identifier_binding(identifier, env)

  def binding_for(_value, _env), do: Bindings.unknown_binding()

  defp fn_signature_binding(signature) do
    binding = binding_with_signature(Bindings.unknown_binding(), signature)

    case signature do
      %{variadic_fixed: count} -> %{binding | arity: {:at_least, count}}
      _ -> binding
    end
  end

  defp identifier_binding(%Identifier{module: module, name: name} = identifier, env) do
    if is_nil(module) and env.defining == name and is_nil(Env.lookup(env, :vars, name)) do
      Bindings.unknown_binding()
    else
      case forward_binding(env, identifier) || Env.get_var(env, identifier) do
        :previous -> %{type: :Unknown, arity: :unknown, intrinsic: :previous}
        %{type: _, arity: _} = binding -> binding
        _ -> Bindings.unknown_binding()
      end
    end
  end

  def arity_for_type({:Fn, arguments, _result}), do: length(arguments)

  def arity_for_type(_type), do: :unknown

  def function_signature(%{signature: signature}), do: signature

  def function_signature(%{type: {:Fn, arguments, result}}),
    do: %{args: arguments, result: result}

  def function_signature(_binding), do: nil

  def list_element_type(types) do
    alternatives =
      types
      |> Enum.flat_map(fn
        {:Union, members} -> members
        type -> [type]
      end)
      |> Enum.reject(&(&1 == :Never))
      |> Enum.uniq()

    cond do
      alternatives == [] -> :Never
      :Unknown in alternatives -> :Unknown
      length(alternatives) == 1 -> hd(alternatives)
      true -> {:Union, alternatives}
    end
  end

  defp tuple_element_type(element, env), do: element |> binding_for(env) |> Map.fetch!(:type)

  def binding_with_signature(binding, nil), do: binding

  def binding_with_signature(binding, %{args: arguments, result: result} = signature) do
    %{
      binding
      | type: Type.substitute({:Fn, arguments, result}, Map.get(signature, :bounds, %{})),
        arity: length(arguments)
    }
    |> Map.delete(:scheme)
    |> Map.put(:signature, signature)
  end

  def binding_with_signature(binding, type) do
    %{binding | type: type, arity: arity_for_type(type)}
    |> Map.drop([:scheme, :signature])
  end

  def instantiate_binding(%{scheme: scheme} = binding) do
    type = Infer.instantiate(scheme)
    binding = binding |> Map.delete(:scheme) |> Map.put(:type, type)

    case {type, Map.get(binding, :signature)} do
      {{:Fn, args, result}, %{args: _, result: _} = sig} ->
        Map.put(binding, :signature, %{sig | args: args, result: result})

      _ ->
        Map.delete(binding, :signature)
    end
  end

  def instantiate_binding(%{signature: %{type_vars: vars} = signature} = binding)
      when vars != [] do
    bounds = Map.get(signature, :bounds, %{})

    mapping =
      Map.new(vars, fn name ->
        {name, if(Map.has_key?(bounds, name), do: Infer.fresh(), else: Infer.fresh_generic())}
      end)

    Enum.each(bounds, fn {name, bound} ->
      Infer.constrain(Map.fetch!(mapping, name), Type.substitute(bound, mapping))
    end)

    type = Type.substitute({:Fn, signature.args, signature.result}, mapping)

    %{binding | type: type}
    |> Map.put(
      :signature,
      %{signature | args: elem(type, 1), result: elem(type, 2), type_vars: []}
      |> Map.put(:generic_variables, Map.values(mapping))
    )
  end

  def instantiate_binding(binding), do: binding

  def infer_fn_signature(params, body, env) do
    arguments = Enum.map(params, fn %Identifier{name: name} -> Env.get_var(env, name).type end)
    result = body |> Elixir.List.last() |> binding_for(env) |> Map.fetch!(:type)

    {:ok,
     %{
       args: arguments,
       result: result,
       bounds: %{},
       display_type: Infer.describe({:Fn, arguments, result})
     }}
  end

  def call_binding(%Identifier{meta: %{checked_binding: binding}}, _env), do: binding

  def call_binding(%Identifier{} = identifier, env), do: Env.get_var(env, identifier)

  def call_binding(expr, env), do: binding_for(expr, env)

  def forward_binding(%{allow_forward_functions: true} = env, %Identifier{module: nil, name: name}) do
    signature = Map.get(env.forward_signatures, name)

    if not is_nil(signature) and is_nil(Env.lookup(env, :vars, name)) and
         is_nil(Env.lookup(env, :defs, {env.current_module, name})) do
      binding_with_signature(Bindings.unknown_binding(), signature)
    end
  end

  def forward_binding(_, _), do: nil

  def pending_local_spec?(env, name) do
    not is_nil(Env.get_module_type(env, {:spec, name})) and
      is_nil(Env.lookup(env, :defs, {env.current_module, name}))
  end

  def constrain_definition(nil, _, _, _), do: :ok

  def constrain_definition(variable, value, env, meta) do
    case Infer.constrain(binding_for(value, env).type, variable) do
      :ok ->
        :ok

      {:error, {a, b}} ->
        error(
          "definição recursiva incompatível: #{Type.format(a)} não é subtipo de #{Type.format(b)}",
          meta
        )
    end
  end
end
