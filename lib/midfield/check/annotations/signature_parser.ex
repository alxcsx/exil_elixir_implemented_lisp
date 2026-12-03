defmodule Midfield.Check.Annotations.SignatureParser do
  @moduledoc """
  **Como interpreta `forall`?** Cria um escopo com parâmetros e verifica seus limites.

  **Onde reconhece `Narrows`?** Somente na assinatura autorizada do Prelude embutido.
  """

  import Midfield.Diagnostics.Diagnostic, only: [error: 2]

  alias Core.{AST, Env}
  alias Core.AST.{Identifier, List, Tuple}
  alias Midfield.Check.Annotations.{TypeAlias, TypeParser}
  alias Midfield.Constants.{Language, SourceFiles}

  @prelude_file SourceFiles.prelude_file()
  @type_operators Language.type_operators()

  def read_spec(
        %List{
          elements: [%Identifier{module: nil, name: :spec}, %Identifier{module: nil} = name, type]
        },
        env
      ) do
    cond do
      name.name in Language.reserved_names() ->
        error("identificador reservado #{name.name}", name.meta)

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

  def read_spec(%List{meta: meta}, _env), do: error("spec inválida", meta)

  defp prev_def_spec(env, name) do
    case Env.lookup(env, :defs, {env.current_module, name}) || Env.get_var(env, name) do
      %{signature: signature} -> signature
      %{type: type} -> type
      _ -> nil
    end
  end

  defp parse_spec_type(
         %List{elements: [%Identifier{module: nil, name: :&} | requirements], meta: meta},
         env,
         name
       ) do
    if requirements == [] do
      error("interseção de tipos precisa de requisitos", meta)
    else
      with {:ok, parsed} <- parse_spec_members(requirements, env) do
        members = Enum.flat_map(parsed, &spec_members/1)

        if Enum.any?(members, &is_integer(spec_arity(&1))) do
          [first | _] = members
          arity = spec_arity(first)

          if is_integer(arity) and Enum.all?(members, &(spec_arity(&1) == arity)),
            do: {:ok, {:Intersection, Enum.uniq(members)}},
            else:
              error(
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

  defp parse_spec_type(type, env, _name), do: TypeParser.parse_type(type, env)

  defp parse_spec_members(members, env) do
    Enum.reduce_while(members, {:ok, []}, fn member, {:ok, acc} ->
      result =
        case member do
          %List{elements: [%Identifier{name: op} | _]} when op in [:forall, :->] ->
            parse_signature(member, env)

          _ ->
            TypeParser.parse_type(member, env)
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
         %List{
           elements: [
             %Identifier{module: nil, name: :forall},
             %Tuple{elements: variables},
             signature
           ]
         },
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
         %List{
           elements: [
             %Identifier{module: nil, name: :forall},
             %Identifier{module: nil} = variable,
             signature
           ]
         },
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
             %Identifier{module: nil, name: :->},
             %Tuple{elements: args},
             %List{
               elements: [
                 %Identifier{module: nil, name: :Narrows},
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
      with {:ok, types} <- TypeParser.parse_types(args, env) do
        bool = {:Union, [{:Symbol, true}, {:Symbol, false}]}
        {:ok, %{args: types, result: bool, predicate: {value, type}}}
      end
    else
      error("assinatura de predicado inválida ou fora do Prelude", meta)
    end
  end

  defp parse_signature(
         %List{elements: [%Identifier{module: nil, name: :->}, %Tuple{elements: args}, result]},
         env
       ) do
    with {:ok, argument_types} <- TypeParser.parse_types(args, env),
         {:ok, result_type} <- TypeParser.parse_type(result, env) do
      {:ok, %{args: argument_types, result: result_type}}
    end
  end

  defp parse_signature(type, _env),
    do: error("assinatura de função inválida", type.meta)

  defp check_type_parameter(%Identifier{module: module, name: name, meta: meta} = parameter, env) do
    if is_nil(module) and name in @type_operators do
      cond do
        Env.has_var?(env, name) ->
          error("nome de tipo coincide com variável: #{name}", meta)

        Env.has_type?(env, name) ->
          error("tipo já declarado: #{name}", meta)

        true ->
          :ok
      end
    else
      with :ok <- TypeAlias.check_type_name(parameter, env) do
        if Map.has_key?(env.types, {env.current_module, name}) do
          error("tipo já declarado: #{name}", meta)
        else
          :ok
        end
      end
    end
  end

  def bind_forall_parameters(parameters, env) do
    Enum.reduce_while(parameters, {:ok, env, []}, fn
      %Identifier{module: nil, name: name} = parameter, {:ok, current_env, names} ->
        case check_type_parameter(parameter, current_env) do
          :ok ->
            {:cont, {:ok, Env.put_type(current_env, name, {:type_var, name}), [name | names]}}

          {:error, _} = error ->
            {:halt, error}
        end

      %List{elements: [%Identifier{module: nil, name: name} = parameter, bound]},
      {:ok, current_env, names} ->
        with :ok <- check_type_parameter(parameter, current_env),
             {:ok, parsed_bound} <- TypeParser.parse_type(bound, current_env) do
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
end
