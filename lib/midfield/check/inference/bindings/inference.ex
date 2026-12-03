defmodule Midfield.Check.Inference.Bindings.Inference do
  @moduledoc """
  **Quais nós trata?** Funções, escopos locais, condicionais, mapas e expressões de subtipagem.

  **O que sai?** Um mapa de vínculo com informações utilizáveis pela checagem.
  """

  alias Core.{AST, Env, Type}
  alias Core.AST.{Identifier, Tuple}
  alias Midfield.Check.Annotations.TypeParser
  alias Midfield.Check.Inference.Bindings.Binding
  alias Midfield.Constants.Bindings

  def fn_binding(%Tuple{elements: params, meta: tmeta} = tup, body, env) do
    result =
      case Binding.bind_fn_params(tup, Env.new(env)) do
        {:ok, fn_env} ->
          body |> Elixir.List.last() |> Binding.binding_for(fn_env) |> Map.fetch!(:type)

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

  def let_binding([], body, env) do
    Binding.binding_for(Elixir.List.last(body), Env.new(env))
  end

  def let_binding(bindings, body, env) do
    pairs = Enum.chunk_every(bindings, 2)

    let_env =
      Enum.reduce_while(pairs, {:ok, Env.new(env)}, fn
        [%Identifier{} = name, value], {:ok, current_env} ->
          case Binding.bind_name(name, current_env, Binding.binding_for(value, current_env)) do
            {:ok, next_env} -> {:cont, {:ok, next_env}}
            {:error, _} -> {:halt, :error}
          end

        _, _acc ->
          {:halt, :error}
      end)

    case let_env do
      {:ok, final_let_env} -> Binding.binding_for(Elixir.List.last(body), final_let_env)
      :error -> Bindings.unknown_binding()
    end
  end

  def if_binding(yes, no, env) do
    yes_binding = Binding.binding_for(yes, env)
    no_binding = Binding.binding_for(no, env)

    if yes_binding == no_binding do
      yes_binding
    else
      type = Binding.list_element_type([yes_binding.type, no_binding.type])

      %{type: type, arity: Binding.arity_for_type(type)}
    end
  end

  def map_binding(pairs, env) do
    pairs
    |> Enum.reduce_while({:ok, %{}}, fn
      {%AST.Literal{type: :Key, value: key}, value}, {:ok, fields} ->
        value_type = value |> Binding.binding_for(env) |> Map.fetch!(:type)
        {:cont, {:ok, Map.put(fields, key, value_type)}}

      _, {:ok, _} ->
        {:halt, :unknown}
    end)
    |> case do
      {:ok, fields} -> %{type: {:Map, fields}, arity: :unknown}
      :unknown -> %{type: :Map, arity: :unknown}
    end
  end

  def subtype_binding(type1, type2, env) do
    case {TypeParser.parse_type(type1, env), TypeParser.parse_type(type2, env)} do
      {{:ok, t1}, {:ok, t2}} ->
        val = Type.subtype?(t1, t2)
        %{type: {:Symbol, val}, arity: :unknown}

      _ ->
        %{type: {:Union, [{:Symbol, true}, {:Symbol, false}]}, arity: :unknown}
    end
  end
end
