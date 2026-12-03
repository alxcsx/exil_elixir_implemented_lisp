defmodule Midfield.Binding do
  @moduledoc false

  alias Core.AST
  alias Core.AST.{Identifier, List, Tuple}
  alias Core.Env
  alias Core.Infer
  alias Core.Type
  alias Midfield.{TypeChecker, TypeParser}

  @unknown_binding %{type: :Unknown, arity: :unknown}

  def unknown_binding, do: @unknown_binding

  def bind_fn_params(%Tuple{elements: params, meta: tuple_meta}, env) do
    case tuple_meta[:variadic] do
      nil ->
        bind_param_types(params, Elixir.List.duplicate(@unknown_binding, length(params)), env)

      fixed_count ->
        bindings =
          Elixir.List.duplicate(@unknown_binding, fixed_count) ++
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
        {:halt, TypeChecker.error("parâmetros devem ser identificadores", meta)}
    end)
  end

  def bind_name(%Identifier{name: name, meta: meta}, env, binding) do
    cond do
      name == :Any ->
        TypeParser.removed_any(meta)

      name in TypeChecker.reserved_names() ->
        TypeChecker.error("identificador reservado #{name}", meta)

      Map.has_key?(env.vars, name) ->
        TypeChecker.error("declaração duplicada de #{name}", meta)

      Env.has_type?(env, name) ->
        TypeChecker.error("nome de variável coincide com tipo: #{name}", meta)

      true ->
        {:ok, Env.put_var(env, name, binding)}
    end
  end

  def binding_for(%List{meta: %{result_type: type}}, _env),
    do: %{type: type, arity: arity_for_type(type)}

  def binding_for(
        %List{elements: [%Identifier{name: :fn} | _], meta: %{inferred_signature: signature}},
        _env
      ) do
    binding = binding_with_signature(@unknown_binding, signature)

    case signature do
      %{variadic_fixed: count} -> %{binding | arity: {:at_least, count}}
      _ -> binding
    end
  end

  def binding_for(
        %List{
          elements: [%Identifier{name: :fn}, %Tuple{elements: params, meta: tmeta} = tup | body]
        },
        env
      ) do
    result =
      case bind_fn_params(tup, Env.new(env)) do
        {:ok, fn_env} ->
          body |> Elixir.List.last() |> binding_for(fn_env) |> Map.fetch!(:type)

        {:error, _} ->
          :Unknown
      end

    case tmeta[:variadic] do
      nil ->
        %{
          type: {:Fn, Elixir.List.duplicate(:Unknown, length(params)), result},
          arity: length(params)
        }

      fixed_count ->
        param_types = Elixir.List.duplicate(:Unknown, fixed_count) ++ [{:List, :Unknown}]

        %{
          type: {:Fn, param_types, result},
          arity: {:at_least, fixed_count}
        }
    end
  end

  def binding_for(
        %List{elements: [%Identifier{name: :let}, %Tuple{elements: []} | body]},
        env
      ) do
    binding_for(Elixir.List.last(body), Env.new(env))
  end

  def binding_for(
        %List{
          elements: [
            %Identifier{name: :let},
            %Tuple{elements: bindings} | body
          ]
        },
        env
      ) do
    pairs = Enum.chunk_every(bindings, 2)

    let_env =
      Enum.reduce_while(pairs, {:ok, Env.new(env)}, fn
        [%Identifier{} = name, value], {:ok, current_env} ->
          case bind_name(name, current_env, binding_for(value, current_env)) do
            {:ok, next_env} -> {:cont, {:ok, next_env}}
            {:error, _} -> {:halt, :error}
          end

        _, _acc ->
          {:halt, :error}
      end)

    case let_env do
      {:ok, final_let_env} -> binding_for(Elixir.List.last(body), final_let_env)
      :error -> @unknown_binding
    end
  end

  def binding_for(
        %List{elements: [%Identifier{name: :if}, _condition, yes, no], meta: meta},
        env
      )
      when not is_map_key(meta, :result_type) do
    yes_binding = binding_for(yes, env)
    no_binding = binding_for(no, env)

    if yes_binding == no_binding do
      yes_binding
    else
      type = list_element_type([yes_binding.type, no_binding.type])

      %{type: type, arity: arity_for_type(type)}
    end
  end

  def binding_for(%List{elements: [%Identifier{name: name} | _]} = node, _env)
      when name in [:_ffi, :_unsafe_ffi] do
    case ffi_target(node) do
      {:ok, _, _, arity} ->
        %{type: {:Fn, Elixir.List.duplicate(:Unknown, arity), :Unknown}, arity: arity}

      :error ->
        @unknown_binding
    end
  end

  def binding_for(%AST.Literal{type: :Key, value: value}, _env),
    do: %{type: {:Symbol, value}, arity: :unknown}

  def binding_for(%AST.Literal{type: :Type}, _env),
    do: %{type: :Unknown, arity: :unknown}

  def binding_for(%AST.Literal{type: type}, _env) when type in [:Int, :Float, :Str],
    do: %{type: type, arity: :unknown}

  def binding_for(%Tuple{elements: elements}, env) do
    types = Enum.map(elements, &tuple_element_type(&1, env))
    %{type: {:Tuple, types}, arity: :unknown}
  end

  def binding_for(%AST.Map{pairs: pairs}, env) do
    pairs
    |> Enum.reduce_while({:ok, %{}}, fn
      {%AST.Literal{type: :Key, value: key}, value}, {:ok, fields} ->
        value_type = value |> binding_for(env) |> Map.fetch!(:type)
        {:cont, {:ok, Map.put(fields, key, value_type)}}

      _, {:ok, _} ->
        {:halt, :unknown}
    end)
    |> case do
      {:ok, fields} -> %{type: {:Map, fields}, arity: :unknown}
      :unknown -> %{type: :Map, arity: :unknown}
    end
  end

  def binding_for(
        %List{elements: [%Identifier{name: :"Type/prev"}, _], meta: %{checked_binding: binding}},
        _env
      ),
      do: binding

  def binding_for(
        %List{elements: [%Identifier{name: :"Type/prev"}, %Identifier{name: name}]},
        env
      ),
      do: Map.get(env.prev_bindings, {:var, name}, @unknown_binding)

  def binding_for(%Identifier{meta: %{checked_binding: binding}}, _env), do: binding

  def binding_for(%Identifier{name: name}, env) do
    if env.defining == name and is_nil(Env.lookup(env, :vars, name)) do
      @unknown_binding
    else
      case forward_binding(env, name) || Env.get_var(env, name) do
        %{type: _, arity: _} = binding -> binding
        _ -> @unknown_binding
      end
    end
  end

  def binding_for(
        %List{elements: [%Identifier{name: :"<:"}, type1, type2]},
        env
      ) do
    case {TypeParser.parse_type(type1, env), TypeParser.parse_type(type2, env)} do
      {{:ok, t1}, {:ok, t2}} ->
        val = Type.subtype?(t1, t2)
        %{type: {:Symbol, val}, arity: :unknown}

      _ ->
        %{type: {:Union, [{:Symbol, true}, {:Symbol, false}]}, arity: :unknown}
    end
  end

  def binding_for(_value, _env), do: @unknown_binding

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

    Enum.each(bounds, fn
      {_name, :Dynamic} -> :ok
      {name, bound} -> Infer.constrain(Map.fetch!(mapping, name), Type.substitute(bound, mapping))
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
  def call_binding(%Identifier{name: name}, env), do: Env.get_var(env, name)
  def call_binding(expr, env), do: binding_for(expr, env)

  def forward_binding(%{allow_forward_functions: true} = env, name) do
    signature = Map.get(env.forward_signatures, name)

    if not is_nil(signature) and is_nil(Env.lookup(env, :vars, name)) and
         is_nil(Env.lookup(env, :defs, {env.current_module, name})) do
      binding_with_signature(@unknown_binding, signature)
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
        TypeChecker.error(
          "definição recursiva incompatível: #{Type.format(a)} não é subtipo de #{Type.format(b)}",
          meta
        )
    end
  end

  def ffi_target(%List{
        elements: [
          %Identifier{name: name},
          %AST.Literal{type: :Key, value: mod},
          %AST.Literal{type: :Key, value: fun},
          %AST.Literal{type: :Int, value: arity}
        ]
      })
      when name in [:_ffi, :_unsafe_ffi] and is_atom(mod) and is_atom(fun) and arity in 0..255,
      do: {:ok, mod, fun, arity}

  def ffi_target(_), do: :error

  def public_ffi_name(name), do: name

  def invalid_ffi(name, meta),
    do:
      TypeChecker.error(
        "forma #{name} inválida: esperado módulo, função e aridade não negativa",
        meta
      )

  def annotate_ffi_binding(binding, value) do
    case ffi_target(value) do
      {:ok, Core.AST, function, 1} ->
        literal_type = Map.get(%{int: :Int, float: :Float, str: :Str, key: :Symbol}, function)

        case {binding.type, binding[:signature], literal_type} do
          {{:Fn, args, _}, %{} = signature, type} when not is_nil(type) ->
            result = {:AstLiteral, type}
            %{binding | type: {:Fn, args, result}, signature: %{signature | result: result}}

          _ ->
            binding
        end

      {:ok, module, _, _} when module not in [Core.AST, Midfield.TypeCase] ->
        case value do
          %List{elements: [%Identifier{name: :_ffi} | _]} ->
            Map.put(binding, :ffi_unwrap, true)

          _ ->
            binding
        end

      _ ->
        binding
    end
  end

  def unwrap_ffi_argument({:AstLiteral, type}, true), do: type
  def unwrap_ffi_argument(type, _), do: type
end
