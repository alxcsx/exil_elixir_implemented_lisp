defmodule Midfield.Check.Annotations.TypeParser do
  @moduledoc false

  import Midfield.Diagnostics.Diagnostic, only: [error: 2]

  alias Core.{AST, Env, Type}
  alias Core.AST.{Identifier, List, Tuple}
  alias Midfield.Check.Annotations.{SignatureParser, TypeAlias}
  alias Midfield.Constants.Language

  @removed_types Language.removed_types()

  @primitive_types Language.primitive_types()
  @type_operators Language.type_operators()

  def primitive_types, do: @primitive_types

  def type_operators, do: @type_operators

  defdelegate read_spec(form, env), to: SignatureParser
  defdelegate spec_arity(spec), to: SignatureParser
  defdelegate spec_members(spec), to: SignatureParser
  defdelegate parse_type_definition(type, env), to: TypeAlias
  defdelegate check_type_name(name, env), to: TypeAlias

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

  def removed_type(name, meta), do: error("#{name} foi removido; use Unknown", meta)

  def parse_type(%Identifier{name: name, meta: meta}, _env) when name in @removed_types,
    do: removed_type(name, meta)

  def parse_type(%List{elements: [%Identifier{name: name} | _], meta: meta}, _env)
      when name in @removed_types,
      do: removed_type(name, meta)

  def parse_type(name, _env) when name in @removed_types, do: removed_type(name, %{})

  def parse_type(type, _env) when is_atom(type) or (is_tuple(type) and not is_struct(type)),
    do: {:ok, type}

  def parse_type(%Identifier{name: name}, _env) when name in @primitive_types, do: {:ok, name}

  def parse_type(%Identifier{name: name, meta: meta}, env) do
    case Env.get_type(env, name) do
      nil ->
        error("tipo não declarado: #{name}", meta)

      {:self_type, _name, key, []} ->
        {:ok, {:Self, key}}

      {:self_type, name, _key, _params} ->
        error("tipo genérico #{name} exige argumentos", meta)

      %{params: _} ->
        error("tipo genérico #{name} exige argumentos", meta)

      type ->
        {:ok, type}
    end
  end

  def parse_type(
        %List{elements: [%Identifier{name: :"Type/prev"} | _]} = node,
        env
      ),
      do: parse_prev_type(node, env)

  def parse_type(
        %List{
          elements: [%List{elements: [%Identifier{name: :"Type/prev"}, %Identifier{}]} | _]
        } = node,
        env
      ),
      do: parse_prev_type(node, env)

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
      error("interseção de tipos precisa de requisitos", meta)
    else
      with {:ok, types} <- parse_types(requirements, env), do: {:ok, {:Intersection, types}}
    end
  end

  def parse_type(%List{elements: [%Identifier{name: name} | arguments], meta: meta}, env),
    do: parse_named_type(name, arguments, env, meta)

  def parse_type(%Tuple{elements: elements}, env) do
    with {:ok, types} <- parse_types(elements, env), do: {:ok, {:Tuple, types}}
  end

  def parse_type(%AST.Map{pairs: pairs}, env), do: parse_map_type(pairs, env)

  def parse_type(%AST.Literal{type: :Type, value: type}, _env),
    do: {:ok, type}

  def parse_type(%AST.Literal{type: :Key, value: name}, _env),
    do: {:ok, {:Symbol, name}}

  def parse_type(type, _env) do
    meta = if is_struct(type) or is_map(type), do: Map.get(type, :meta, %{}), else: %{}
    error("tipo desconhecido ou ainda não suportado", meta)
  end

  defp parse_prev_type(
         %List{
           elements: [%Identifier{name: :"Type/prev"}, %Identifier{name: target}],
           meta: meta
         },
         env
       ) do
    case Map.fetch(env.prev_bindings, {:type, target}) do
      {:ok, %{params: _}} ->
        error("tipo genérico #{target} exige argumentos", meta)

      {:ok, type} ->
        {:ok, type}

      :error ->
        case Map.fetch(env.prev_bindings, {:spec, target}) do
          {:ok, type} -> {:ok, type}
          :error -> error("sem definição anterior para #{target}", meta)
        end
    end
  end

  defp parse_prev_type(%List{elements: [%Identifier{name: :"Type/prev"} | _], meta: meta}, _env),
    do: error("Type/prev espera um identificador", meta)

  defp parse_prev_type(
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
        TypeAlias.apply_type_alias(target, alias_type, arguments, env, meta)

      :error ->
        error("sem definição anterior para #{target}", meta)
    end
  end

  defp parse_named_type(name, arguments, env, meta) do
    case Env.get_type(env, name) do
      {:self_type, name, _key, []} ->
        error("tipo #{name} não aceita argumentos", meta)

      {:self_type, name, key, params} ->
        arg_names =
          Enum.map(arguments, fn
            %Identifier{name: arg_name} -> arg_name
            _ -> nil
          end)

        if arg_names == params do
          {:ok, {:Self, key}}
        else
          error(
            "referência recursiva a #{name} deve usar os mesmos parâmetros",
            meta
          )
        end

      alias_type ->
        TypeAlias.apply_type_alias(name, alias_type, arguments, env, meta)
    end
  end

  defp parse_map_type(pairs, env) do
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

  def bounded_subtype?({:type_var, name} = actual, expected, env) do
    actual == expected or
      case Env.get_type_bound(env, name) do
        nil -> Type.subtype?(actual, expected)
        bound -> Type.subtype?(bound, expected)
      end
  end

  def bounded_subtype?(actual, expected, _env), do: Type.subtype?(actual, expected)
end
