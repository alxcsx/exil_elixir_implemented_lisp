defmodule Midfield.Check.Annotations.TypeAlias do
  @moduledoc """
  **O que valida na recursão?** Verifica se o corpo contém autorreferência e se ela ocorre sob uma construção contrativa.

  **O que acontece na aplicação?** Confere aridade e limites dos parâmetros e substitui os argumentos no corpo.
  """

  import Midfield.Diagnostics.Diagnostic, only: [error: 2]

  alias Core.AST.{Identifier, List, Tuple}
  alias Core.{Env, Type}
  alias Midfield.Check.Annotations.{SignatureParser, TypeParser}
  alias Midfield.Constants.Language

  def parse_type_definition(
        %List{
          elements: [%Identifier{module: nil, name: :forall}, %Tuple{elements: parameters}, body],
          meta: meta
        },
        env
      ) do
    with {:ok, type_env, names} <-
           SignatureParser.bind_forall_parameters(parameters, Env.new(env)) do
      {self_key, type_env} = update_self_type_params(type_env, names)

      with {:ok, parsed_body} <- TypeParser.parse_type(body, type_env),
           {:ok, final_body} <- finalize_recursive_body(parsed_body, self_key, meta) do
        bounds =
          Map.new(names, fn name -> {name, Env.get_type_bound(type_env, name)} end)
          |> Map.reject(fn {_name, bound} -> is_nil(bound) end)

        {:ok,
         %{
           params: names,
           bounds: bounds,
           body: with_recursive_parameters(final_body, self_key, names)
         }}
      end
    end
  end

  def parse_type_definition(type, env) do
    self_key = current_self_key(env)
    meta = if is_struct(type) or is_map(type), do: Map.get(type, :meta, %{}), else: %{}

    with {:ok, parsed} <- TypeParser.parse_type(type, env) do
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
        error("tipo recursivo não contrativo: #{name}", meta)
      end
    else
      {:ok, body}
    end
  end

  defp with_recursive_parameters({:Rec, {name, id} = key, body}, key, [_ | _] = names),
    do: {:Rec, {name, id, Enum.map(names, &{:type_var, &1})}, body}

  defp with_recursive_parameters(body, _key, _names), do: body

  defp has_self?({:Self, key}, key), do: true

  defp has_self?(type, key), do: Type.any_child?(type, &has_self?(&1, key))

  defp contractive?({:Self, key}, key), do: false

  defp contractive?({tag, members}, key) when tag in [:Union, :Intersection],
    do: Enum.all?(members, &contractive?(&1, key))

  defp contractive?({:Rec, _, body}, key), do: contractive?(body, key)

  defp contractive?(_type, _key), do: true

  def apply_type_alias(
        name,
        %{params: parameters, body: body} = alias_type,
        arguments,
        env,
        meta
      ) do
    if length(arguments) == length(parameters) do
      with {:ok, types} <- TypeParser.parse_types(arguments, env),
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
      error("tipo #{name} espera #{length(parameters)} argumento(s)", meta)
    end
  end

  def apply_type_alias(name, nil, _arguments, _env, meta),
    do: error("tipo não declarado: #{name}", meta)

  def apply_type_alias(name, _other, _arguments, _env, meta),
    do: error("tipo #{name} não aceita argumentos", meta)

  defp check_alias_bounds(parameters, types, bounds, env, meta) do
    parameters
    |> Enum.zip(types)
    |> Enum.reduce_while({:ok, %{}}, fn {name, type}, {:ok, substitutions} ->
      case Map.get(bounds, name) do
        nil ->
          {:cont, {:ok, Map.put(substitutions, name, type)}}

        bound ->
          required = Type.substitute(bound, substitutions)

          if TypeParser.bounded_subtype?(type, required, env) do
            {:cont, {:ok, Map.put(substitutions, name, type)}}
          else
            {:halt,
             error(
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

  def check_type_name(%Identifier{module: nil, name: name, meta: meta}, env) do
    cond do
      name in Language.reserved_names() ->
        error("nome de tipo reservado: #{name}", meta)

      Env.has_var?(env, name) ->
        error("nome de tipo coincide com variável: #{name}", meta)

      true ->
        :ok
    end
  end

  def check_type_name(%Identifier{meta: meta}, _env),
    do: error("declaração de tipo exige um nome sem módulo", meta)
end
