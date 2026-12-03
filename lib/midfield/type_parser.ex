defmodule Midfield.TypeParser do
  @moduledoc false

  alias Core.AST
  alias Core.AST.{Identifier, List, Tuple}
  alias Core.Env
  alias Core.Type
  alias Midfield.TypeChecker

  @prelude_file Path.expand("../stdlib/prelude.exl", __DIR__)
  @primitive_types Type.primitive_types()
  @type_operators [:U, :&]

  def primitive_types, do: @primitive_types
  def type_operators, do: @type_operators

  def read_spec(%List{elements: [%Identifier{name: :spec}, %Identifier{} = name, type]}, env) do
    cond do
      name.name == :Any ->
        removed_any(name.meta)

      name.name in TypeChecker.reserved_names() ->
        TypeChecker.error("identificador reservado #{name.name}", name.meta)

      true ->
        prev = Env.get_module_type(env, {:spec, name.name}) || prev_def_spec(env, name.name)

        spec_env =
          if prev,
            do: %{env | prev_bindings: Map.put(env.prev_bindings, {:spec, name.name}, prev)},
            else: env

        with {:ok, parsed_type} <- parse_spec_type(type, spec_env, name) do
          {:ok, name.name, parsed_type}
        end
    end
  end

  def read_spec(%List{meta: meta}, _env), do: TypeChecker.error("spec inválida", meta)

  defp prev_def_spec(env, name) do
    case Env.lookup(env, :defs, {env.current_module, name}) || Env.get_var(env, name) do
      %{signature: signature} -> signature
      %{type: type} -> type
      _ -> nil
    end
  end

  defp parse_spec_type(
         %List{elements: [%Identifier{name: :&} | requirements], meta: meta},
         env,
         name
       ) do
    if requirements == [] do
      TypeChecker.error("interseção de tipos precisa de requisitos", meta)
    else
      with {:ok, parsed} <- parse_spec_members(requirements, env) do
        members = Enum.flat_map(parsed, &spec_members/1)

        if Enum.any?(members, &is_integer(spec_arity(&1))) do
          [first | _] = members
          arity = spec_arity(first)

          if is_integer(arity) and Enum.all?(members, &(spec_arity(&1) == arity)),
            do: {:ok, {:Intersection, Enum.uniq(members)}},
            else:
              TypeChecker.error(
                "specs de #{name.name} exigem funções com a mesma aridade",
                name.meta
              )
        else
          {:ok, {:Intersection, Enum.uniq(members)}}
        end
      end
    end
  end

  defp parse_spec_type(
         %List{elements: [%Identifier{name: op} | _]} = type,
         env,
         _name
       )
       when op in [:forall, :->],
       do: parse_signature(type, env)

  defp parse_spec_type(type, env, _name), do: parse_type(type, env)

  defp parse_spec_members(members, env) do
    Enum.reduce_while(members, {:ok, []}, fn member, {:ok, acc} ->
      result =
        case member do
          %List{elements: [%Identifier{name: op} | _]} when op in [:forall, :->] ->
            parse_signature(member, env)

          _ ->
            parse_type(member, env)
        end

      case result do
        {:ok, parsed} -> {:cont, {:ok, [parsed | acc]}}
        {:error, _} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, reversed} -> {:ok, Enum.reverse(reversed)}
      error -> error
    end
  end

  def spec_arity({:Fn, args, _}), do: length(args)
  def spec_arity(%{args: args}), do: length(args)
  def spec_arity(_), do: nil

  def spec_members(%{args: args, result: result} = signature) do
    if Map.get(signature, :type_vars, []) == [], do: [{:Fn, args, result}], else: [signature]
  end

  def spec_members({:Intersection, members}), do: members
  def spec_members(type), do: [type]

  defp parse_signature(
         %List{elements: [%Identifier{name: :forall}, %Tuple{elements: variables}, signature]},
         env
       ) do
    with {:ok, type_env, names} <- bind_forall_parameters(variables, Env.new(env)),
         {:ok, parsed} <- parse_signature(signature, type_env) do
      bounds =
        Map.new(names, fn name -> {name, Env.get_type_bound(type_env, name)} end)
        |> Map.reject(fn {_name, bound} -> is_nil(bound) end)

      {:ok, parsed |> Map.put(:type_vars, names) |> Map.put(:bounds, bounds)}
    end
  end

  defp parse_signature(
         %List{elements: [%Identifier{name: :forall}, %Identifier{} = variable, signature]},
         env
       ) do
    with :ok <- check_type_parameter(variable, env),
         {:ok, parsed} <-
           parse_signature(
             signature,
             Env.new(env) |> Env.put_type(variable.name, {:type_var, variable.name})
           ) do
      {:ok, parsed |> Map.put(:type_vars, [variable.name]) |> Map.put(:bounds, %{})}
    end
  end

  defp parse_signature(
         %List{
           elements: [
             %Identifier{name: :->},
             %Tuple{elements: args},
             %List{
               elements: [
                 %Identifier{name: :Narrows},
                 %AST.Literal{type: :Int, value: value},
                 %AST.Literal{type: :Int, value: type}
               ],
               meta: meta
             }
           ]
         },
         env
       ) do
    if env.current_module == :Prelude and env.file == @prelude_file and
         value in 0..(length(args) - 1)//1 and type in 0..(length(args) - 1)//1 and value != type do
      with {:ok, types} <- parse_types(args, env) do
        bool = {:Union, [{:Symbol, true}, {:Symbol, false}]}
        {:ok, %{args: types, result: bool, predicate: {value, type}}}
      end
    else
      TypeChecker.error("assinatura de predicado inválida ou fora do Prelude", meta)
    end
  end

  defp parse_signature(
         %List{elements: [%Identifier{name: :->}, %Tuple{elements: args}, result]},
         env
       ) do
    with {:ok, argument_types} <- parse_types(args, env),
         {:ok, result_type} <- parse_type(result, env) do
      {:ok, %{args: argument_types, result: result_type}}
    end
  end

  defp parse_signature(type, _env),
    do: TypeChecker.error("assinatura de função inválida", type.meta)

  def parse_types(types, env) do
    Enum.reduce_while(types, {:ok, []}, fn type, {:ok, collected} ->
      case parse_type(type, env) do
        {:ok, parsed} -> {:cont, {:ok, [parsed | collected]}}
        {:error, _} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, reversed} -> {:ok, Enum.reverse(reversed)}
      error -> error
    end
  end

  @doc "Verifica se o tipo t1 é subtipo de t2."
  def subtype?(t1_expr, t2_expr, env) do
    with {:ok, t1} <- parse_type(t1_expr, env),
         {:ok, t2} <- parse_type(t2_expr, env) do
      {:ok, Type.subtype?(t1, t2)}
    end
  end

  def parse_type_definition(
        %List{
          elements: [%Identifier{name: :forall}, %Tuple{elements: parameters}, body],
          meta: meta
        },
        env
      ) do
    with {:ok, type_env, names} <- bind_forall_parameters(parameters, Env.new(env)) do
      {self_key, type_env} = update_self_type_params(type_env, names)

      with {:ok, parsed_body} <- parse_type(body, type_env),
           {:ok, final_body} <- finalize_recursive_body(parsed_body, self_key, meta) do
        bounds =
          Map.new(names, fn name -> {name, Env.get_type_bound(type_env, name)} end)
          |> Map.reject(fn {_name, bound} -> is_nil(bound) end)

        {:ok, %{params: names, bounds: bounds, body: final_body}}
      end
    end
  end

  def parse_type_definition(type, env) do
    self_key = current_self_key(env)
    meta = if is_struct(type) or is_map(type), do: Map.get(type, :meta, %{}), else: %{}

    with {:ok, parsed} <- parse_type(type, env) do
      finalize_recursive_body(parsed, self_key, meta)
    end
  end

  defp update_self_type_params(env, names) do
    parent_types = if env.parent, do: env.parent.types, else: %{}

    case Enum.find(parent_types, fn
           {{mod, _}, {:self_type, _, _, _}} -> mod == env.current_module
           _ -> false
         end) do
      {{_mod, name}, {:self_type, name, key, _}} ->
        {key, Env.put_type(env, name, {:self_type, name, key, names})}

      _ ->
        {nil, env}
    end
  end

  defp current_self_key(env) do
    case Enum.find(env.types, fn
           {{mod, _}, {:self_type, _, _, _}} -> mod == env.current_module
           _ -> false
         end) do
      {_, {:self_type, _, key, _}} -> key
      _ -> nil
    end
  end

  defp finalize_recursive_body(body, nil, _meta), do: {:ok, body}

  defp finalize_recursive_body(body, key, meta) do
    if has_self?(body, key) do
      if contractive?(body, key) do
        {:ok, {:Rec, key, body}}
      else
        {name, _} = key
        TypeChecker.error("tipo recursivo não contrativo: #{name}", meta)
      end
    else
      {:ok, body}
    end
  end

  defp has_self?({:Self, key}, key), do: true
  defp has_self?(type, key), do: Type.any_child?(type, &has_self?(&1, key))

  defp contractive?({:Self, key}, key), do: false

  defp contractive?({tag, members}, key) when tag in [:Union, :Intersection],
    do: Enum.all?(members, &contractive?(&1, key))

  defp contractive?({:Rec, _, body}, key), do: contractive?(body, key)
  defp contractive?(_type, _key), do: true

  def removed_any(meta), do: TypeChecker.error("Any foi removido; use Unknown ou Dynamic", meta)

  def parse_type(%Identifier{name: :Any, meta: meta}, _env), do: removed_any(meta)

  def parse_type(%List{elements: [%Identifier{name: :Any} | _], meta: meta}, _env),
    do: removed_any(meta)

  def parse_type(:Any, _env), do: removed_any(%{})

  def parse_type(type, _env) when is_atom(type) or (is_tuple(type) and not is_struct(type)),
    do: {:ok, type}

  def parse_type(%Identifier{name: name}, _env) when name in @primitive_types, do: {:ok, name}

  def parse_type(%Identifier{name: name, meta: meta}, env) do
    case Env.get_type(env, name) do
      nil ->
        TypeChecker.error("tipo não declarado: #{name}", meta)

      {:self_type, _name, key, []} ->
        {:ok, {:Self, key}}

      {:self_type, name, _key, _params} ->
        TypeChecker.error("tipo genérico #{name} exige argumentos", meta)

      %{params: _} ->
        TypeChecker.error("tipo genérico #{name} exige argumentos", meta)

      type ->
        {:ok, type}
    end
  end

  def parse_type(
        %List{elements: [%Identifier{name: :"Type/prev"}, %Identifier{name: target}], meta: meta},
        env
      ) do
    case Map.fetch(env.prev_bindings, {:type, target}) do
      {:ok, %{params: _}} ->
        TypeChecker.error("tipo genérico #{target} exige argumentos", meta)

      {:ok, type} ->
        {:ok, type}

      :error ->
        case Map.fetch(env.prev_bindings, {:spec, target}) do
          {:ok, type} -> {:ok, type}
          :error -> TypeChecker.error("sem definição anterior para #{target}", meta)
        end
    end
  end

  def parse_type(%List{elements: [%Identifier{name: :"Type/prev"} | _], meta: meta}, _env),
    do: TypeChecker.error("Type/prev espera um identificador", meta)

  def parse_type(
        %List{
          elements: [
            %List{elements: [%Identifier{name: :"Type/prev"}, %Identifier{name: target}]}
            | arguments
          ],
          meta: meta
        },
        env
      ) do
    case Map.fetch(env.prev_bindings, {:type, target}) do
      {:ok, alias_type} ->
        apply_type_alias(target, alias_type, arguments, env, meta)

      :error ->
        TypeChecker.error("sem definição anterior para #{target}", meta)
    end
  end

  def parse_type(%List{elements: [%Identifier{name: :List}, element]}, env) do
    with {:ok, type} <- parse_type(element, env), do: {:ok, {:List, type}}
  end

  def parse_type(
        %List{elements: [%Identifier{name: :->}, %Tuple{elements: arguments}, result]},
        env
      ) do
    with {:ok, argument_types} <- parse_types(arguments, env),
         {:ok, result_type} <- parse_type(result, env) do
      {:ok, {:Fn, argument_types, result_type}}
    end
  end

  def parse_type(%List{elements: [%Identifier{name: :U} | alternatives]}, env) do
    with {:ok, types} <- parse_types(alternatives, env), do: {:ok, Type.union(types)}
  end

  def parse_type(%List{elements: [%Identifier{name: :&} | requirements], meta: meta}, env) do
    if requirements == [] do
      TypeChecker.error("interseção de tipos precisa de requisitos", meta)
    else
      with {:ok, types} <- parse_types(requirements, env), do: {:ok, {:Intersection, types}}
    end
  end

  def parse_type(%List{elements: [%Identifier{name: name} | arguments], meta: meta}, env) do
    case Env.get_type(env, name) do
      {:self_type, name, _key, []} ->
        TypeChecker.error("tipo #{name} não aceita argumentos", meta)

      {:self_type, name, key, params} ->
        arg_names =
          Enum.map(arguments, fn
            %Identifier{name: arg_name} -> arg_name
            _ -> nil
          end)

        if arg_names == params do
          {:ok, {:Self, key}}
        else
          TypeChecker.error(
            "referência recursiva a #{name} deve usar os mesmos parâmetros",
            meta
          )
        end

      alias_type ->
        apply_type_alias(name, alias_type, arguments, env, meta)
    end
  end

  def parse_type(%Tuple{elements: elements}, env) do
    with {:ok, types} <- parse_types(elements, env), do: {:ok, {:Tuple, types}}
  end

  def parse_type(%AST.Map{pairs: pairs}, env) do
    Enum.reduce_while(pairs, {:ok, %{}}, fn
      {%AST.Literal{type: :Key, value: key}, value}, {:ok, types} ->
        case parse_type(value, env) do
          {:ok, type} -> {:cont, {:ok, Map.put(types, key, type)}}
          {:error, _} = error -> {:halt, error}
        end

      _, {:ok, _} ->
        {:halt, {:error, "chaves de tipos de mapa devem ser símbolos"}}
    end)
    |> case do
      {:ok, types} -> {:ok, {:Map, types}}
      error -> error
    end
  end

  def parse_type(%AST.Literal{type: :Type, value: type}, _env),
    do: {:ok, type}

  def parse_type(%AST.Literal{type: :Key, value: name}, _env),
    do: {:ok, {:Symbol, name}}

  def parse_type(type, _env) do
    meta = if is_struct(type) or is_map(type), do: Map.get(type, :meta, %{}), else: %{}
    TypeChecker.error("tipo desconhecido ou ainda não suportado", meta)
  end

  defp apply_type_alias(
         name,
         %{params: parameters, body: body} = alias_type,
         arguments,
         env,
         meta
       ) do
    if length(arguments) == length(parameters) do
      with {:ok, types} <- parse_types(arguments, env),
           :ok <-
             check_alias_bounds(
               parameters,
               types,
               Map.get(alias_type, :bounds, %{}),
               env,
               meta
             ) do
        substitutions = parameters |> Enum.zip(types) |> Map.new()
        {:ok, Type.substitute(body, substitutions)}
      end
    else
      TypeChecker.error("tipo #{name} espera #{length(parameters)} argumento(s)", meta)
    end
  end

  defp apply_type_alias(name, nil, _arguments, _env, meta),
    do: TypeChecker.error("tipo não declarado: #{name}", meta)

  defp apply_type_alias(name, _other, _arguments, _env, meta),
    do: TypeChecker.error("tipo #{name} não aceita argumentos", meta)

  defp check_alias_bounds(parameters, types, bounds, env, meta) do
    parameters
    |> Enum.zip(types)
    |> Enum.reduce_while({:ok, %{}}, fn {name, type}, {:ok, substitutions} ->
      case Map.get(bounds, name) do
        nil ->
          {:cont, {:ok, Map.put(substitutions, name, type)}}

        bound ->
          required = Type.substitute(bound, substitutions)

          if bounded_subtype?(type, required, env) do
            {:cont, {:ok, Map.put(substitutions, name, type)}}
          else
            {:halt,
             TypeChecker.error(
               "tipo #{Type.format(type)} não satisfaz o limite de #{name}: #{Type.format(required)}",
               meta
             )}
          end
      end
    end)
    |> case do
      {:ok, _substitutions} -> :ok
      error -> error
    end
  end

  def check_type_name(%Identifier{name: name, meta: meta}, env) do
    cond do
      name == :Any ->
        removed_any(meta)

      name in TypeChecker.reserved_names() ->
        TypeChecker.error("nome de tipo reservado: #{name}", meta)

      Env.has_var?(env, name) ->
        TypeChecker.error("nome de tipo coincide com variável: #{name}", meta)

      true ->
        :ok
    end
  end

  defp check_type_parameter(%Identifier{name: name, meta: meta} = parameter, env) do
    if name in @type_operators do
      cond do
        Env.has_var?(env, name) ->
          TypeChecker.error("nome de tipo coincide com variável: #{name}", meta)

        Env.has_type?(env, name) ->
          TypeChecker.error("tipo já declarado: #{name}", meta)

        true ->
          :ok
      end
    else
      with :ok <- check_type_name(parameter, env) do
        if Map.has_key?(env.types, {env.current_module, name}) do
          TypeChecker.error("tipo já declarado: #{name}", meta)
        else
          :ok
        end
      end
    end
  end

  defp bind_forall_parameters(parameters, env) do
    Enum.reduce_while(parameters, {:ok, env, []}, fn
      %Identifier{name: name} = parameter, {:ok, current_env, names} ->
        case check_type_parameter(parameter, current_env) do
          :ok ->
            {:cont, {:ok, Env.put_type(current_env, name, {:type_var, name}), [name | names]}}

          {:error, _} = error ->
            {:halt, error}
        end

      %List{elements: [%Identifier{name: name} = parameter, bound]}, {:ok, current_env, names} ->
        with :ok <- check_type_parameter(parameter, current_env),
             {:ok, parsed_bound} <- parse_type(bound, current_env) do
          next_env =
            current_env
            |> Env.put_type(name, {:type_var, name})
            |> Env.put_type_bound(name, parsed_bound)

          {:cont, {:ok, next_env, [name | names]}}
        else
          {:error, _} = error -> {:halt, error}
        end

      _, _ ->
        {:halt, {:error, "parâmetro de forall inválido"}}
    end)
    |> case do
      {:ok, type_env, names} -> {:ok, type_env, Enum.reverse(names)}
      error -> error
    end
  end

  def bounded_subtype?({:type_var, name} = actual, expected, env) do
    actual == expected or
      case Env.get_type_bound(env, name) do
        nil -> Type.subtype?(actual, expected)
        bound -> Type.subtype?(bound, expected)
      end
  end

  def bounded_subtype?(actual, expected, _env), do: Type.subtype?(actual, expected)
end
