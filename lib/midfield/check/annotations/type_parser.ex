defmodule Midfield.Check.Annotations.TypeParser do
  @moduledoc """
  **O que recebe?** A AST da anotação, acompanhada do ambiente de tipos.

  **Como resolve um nome?** Consulta primitivos ou vínculos no ambiente e expande aplicações de aliases.
  """

  import Midfield.Diagnostics.Diagnostic, only: [error: 2]

  alias Core.{AST, Env, Type}
  alias Core.AST.{Identifier, List, Tuple}
  alias Midfield.Check.Annotations.TypeAlias
  alias Midfield.Constants.Language

  @primitive_types Language.primitive_types()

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

  def parse_type(type, _env) when is_atom(type) or (is_tuple(type) and not is_struct(type)),
    do: {:ok, type}

  def parse_type(%Identifier{module: nil, name: name}, _env) when name in @primitive_types,
    do: {:ok, name}

  def parse_type(%Identifier{meta: meta} = identifier, env) do
    name = Identifier.text(identifier)

    case Env.get_type(env, identifier) do
      missing when missing in [nil, :previous] ->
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

  def parse_type(%List{elements: [%Identifier{module: nil, name: :List}, element]}, env) do
    with {:ok, type} <- parse_type(element, env), do: {:ok, {:List, type}}
  end

  def parse_type(
        %List{
          elements: [%Identifier{module: nil, name: :->}, %Tuple{elements: arguments}, result]
        },
        env
      ) do
    with {:ok, argument_types} <- parse_types(arguments, env),
         {:ok, result_type} <- parse_type(result, env) do
      {:ok, {:Fn, argument_types, result_type}}
    end
  end

  def parse_type(%List{elements: [%Identifier{module: nil, name: :U} | alternatives]}, env) do
    with {:ok, types} <- parse_types(alternatives, env), do: {:ok, Type.union(types)}
  end

  def parse_type(
        %List{elements: [%Identifier{module: nil, name: :&} | requirements], meta: meta},
        env
      ) do
    if requirements == [] do
      error("interseção de tipos precisa de requisitos", meta)
    else
      with {:ok, types} <- parse_types(requirements, env), do: {:ok, {:Intersection, types}}
    end
  end

  def parse_type(%List{elements: [%Identifier{} = head | arguments], meta: meta}, env),
    do: parse_named_type(head, arguments, env, meta)

  def parse_type(
        %List{
          elements: [%List{elements: [%Identifier{} = head | targets]} | arguments],
          meta: meta
        },
        env
      ) do
    if Env.get_type(env, head) == :previous do
      with {:ok, target, type} <- previous_type(targets, [:type], env, meta) do
        TypeAlias.apply_type_alias(target, type, arguments, env, meta)
      end
    else
      error("tipo desconhecido ou ainda não suportado", meta)
    end
  end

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

  defp previous_type([%Identifier{module: nil, name: target}], scopes, env, meta) do
    case Enum.find_value(scopes, &Map.get(env.prev_bindings, {&1, target})) do
      nil -> error("sem definição anterior para #{target}", meta)
      type -> {:ok, target, type}
    end
  end

  defp previous_type(_targets, _scopes, _env, meta),
    do: error("Type/prev espera um identificador", meta)

  defp parse_named_type(head, arguments, env, meta) do
    case Env.get_type(env, head) do
      :previous ->
        with {:ok, target, type} <- previous_type(arguments, [:type, :spec], env, meta) do
          if is_map(type) and Map.has_key?(type, :params),
            do: error("tipo genérico #{target} exige argumentos", meta),
            else: {:ok, type}
        end

      {:self_type, name, _key, []} ->
        error("tipo #{name} não aceita argumentos", meta)

      {:self_type, name, key, params} ->
        arg_names =
          Enum.map(arguments, fn
            %Identifier{module: nil, name: arg_name} -> arg_name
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
        TypeAlias.apply_type_alias(Identifier.text(head), alias_type, arguments, env, meta)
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
