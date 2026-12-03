defmodule Midfield.Call.Arguments do
  @moduledoc false

  import Midfield.Diagnostic, only: [error: 2]

  alias Core.AST
  alias Core.AST.{Identifier, List}
  alias Core.Env
  alias Core.Infer
  alias Core.Type
  alias Midfield.{Binding, Gradual, TypeChecker}

  def check_call_arguments(head, args, env) do
    with {:ok, checked_head, _} <- TypeChecker.check(head, env, :expression) do
      args
      |> Enum.with_index()
      |> Enum.reduce_while({:ok, [checked_head], env}, fn {arg, _index},
                                                          {:ok, checked, current_env} ->
        case TypeChecker.check(arg, current_env, :expression) do
          {:ok, rewritten, next_env} -> {:cont, {:ok, checked ++ [rewritten], next_env}}
          {:error, _} = error -> {:halt, error}
        end
      end)
    end
  end

  def apply_type_predicate(node, args, %{predicate: {value_index, type_index}}) do
    case Enum.at(args, type_index) do
      %AST.Literal{type: :Type, value: type} = literal ->
        with {:ok, pattern} <- testable_type(type, node.meta) do
          node =
            case Enum.at(args, value_index) do
              %Identifier{name: name} ->
                %{node | meta: Map.put(node.meta, :narrows, {name, pattern})}

              _ ->
                node
            end

          {:ok, node, Elixir.List.replace_at(args, type_index, %{literal | value: pattern})}
        end

      _ ->
        error("predicado de tipo espera um descritor de tipo", node.meta)
    end
  end

  def apply_type_predicate(node, args, _signature), do: {:ok, node, args}

  def testable_type(type, meta) do
    case Type.testable(type) do
      {:ok, pattern} -> {:ok, pattern}
      :error -> error("tipo não testável: #{Type.format(type)}", meta)
    end
  end

  def testable_patterns(types, meta) do
    Enum.reduce_while(types, {:ok, []}, fn type, {:ok, acc} ->
      case testable_type(type, meta) do
        {:ok, test} -> {:cont, {:ok, [test | acc]}}
        error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, tests} -> {:ok, Enum.reverse(tests)}
      error -> error
    end
  end

  def checked_call(node, head, args, result, env) do
    {:ok, %{node | elements: [head | args], meta: Map.put(node.meta, :result_type, result)}, env}
  end

  def check_dynamic_call(node, head, args, env) do
    target = {:Fn, Elixir.List.duplicate(:Dynamic, length(args)), :Dynamic}
    checked_call(node, Gradual.narrow_explicitly(head, :Dynamic, target), args, :Dynamic, env)
  end

  def narrow_call_arguments(nodes, expected, signature, env, binding) do
    targets =
      case Map.get(signature, :variadic_fixed) do
        nil ->
          expected

        count ->
          {:List, element} = Enum.at(expected, count)
          Enum.take(expected, count) ++ Elixir.List.duplicate(element, length(nodes) - count)
      end

    Enum.zip_with(nodes, targets, fn arg, target ->
      actual =
        Binding.unwrap_ffi_argument(
          Binding.binding_for(arg, env).type,
          Map.get(binding, :ffi_unwrap, false)
        )

      Gradual.narrow(arg, actual, target)
    end)
  end

  def constrain_arguments([{actual, :Never}], %{exhaustiveness_check: true}) do
    if Infer.coalesce(actual, :negative) == :Never,
      do: :ok,
      else: {:error, {actual, :Never, {actual, :Never}}}
  end

  def constrain_arguments(pairs, meta) do
    pairs
    |> Enum.sort_by(fn {actual, _} -> Gradual.gradual?(actual) end)
    |> Enum.reduce_while(:ok, fn {actual, required}, :ok ->
      if match?({:Fn, _, _}, required), do: Infer.note_use(actual, Map.get(meta, :line, "?"))

      case Gradual.constrain(actual, required) do
        :ok -> {:cont, :ok}
        {:error, detail} -> {:halt, {:error, {actual, required, detail}}}
      end
    end)
  end

  def argument_error(%Identifier{name: name}, actual, :Never, _detail)
      when name in [:absurd, :"Prelude/absurd"],
      do:
        "argumento de absurd: esperado Never; tipos restantes: #{Type.format(Infer.describe(actual))}"

  def argument_error(head, actual, required, {sub, super}) do
    actual_text = Type.format(Infer.describe(actual))
    required_text = Type.format(Infer.describe(required, :negative))
    prefix = "argumento de #{call_name(head)}"

    case Infer.parameter(required) do
      {name, [first, second | _]} ->
        "chamadas incompatíveis do parâmetro #{name}: linha #{first} e linha #{second}; " <>
          "#{prefix} tem tipo #{actual_text}, esperado #{required_text} " <>
          "(#{Type.format(sub)} não é subtipo de #{Type.format(super)})"

      parameter ->
        message = "#{prefix} tem tipo #{actual_text}, esperado #{required_text}"

        case parameter do
          {name, _} -> message <> " para o parâmetro #{name}"
          nil -> message
        end
    end
  end

  def solver_pairs(args, expected, signature, env, binding) do
    types =
      Enum.map(
        args,
        &Binding.unwrap_ffi_argument(
          Binding.binding_for(&1, env).type,
          Map.get(binding, :ffi_unwrap, false)
        )
      )

    case Map.get(signature, :variadic_fixed) do
      nil ->
        Enum.zip(types, expected)

      count ->
        {fixed, rest} = Enum.split(types, count)

        Enum.zip(fixed, Enum.take(expected, count)) ++
          [
            {{:List, if(rest == [], do: :Never, else: Binding.list_element_type(rest))},
             Enum.at(expected, count)}
          ]
    end
  end

  def call_name(%Identifier{name: name}), do: name
  def call_name(_head), do: "função"

  def check_arity(%Identifier{name: name}, actual, env, meta) do
    case Binding.forward_binding(env, name) || Env.get_var(env, name) do
      %{arity: expected} when is_integer(expected) and expected != actual ->
        error("#{name} espera #{expected} argumento(s), recebeu #{actual}", meta)

      %{arity: {:at_least, minimum}} when actual < minimum ->
        error(
          "#{name} espera ao menos #{minimum} argumento(s), recebeu #{actual}",
          meta
        )

      _ ->
        :ok
    end
  end

  def check_arity(%List{} = function, actual, env, meta) do
    case Binding.binding_for(function, env) do
      %{arity: expected} when is_integer(expected) and expected != actual ->
        error(
          "função anônima espera #{expected} argumento(s), recebeu #{actual}",
          meta
        )

      %{arity: {:at_least, minimum}} when actual < minimum ->
        error(
          "função anônima espera ao menos #{minimum} argumento(s), recebeu #{actual}",
          meta
        )

      _ ->
        :ok
    end
  end

  def check_arity(_function, _actual, _env, _meta), do: :ok

  def check_callability(head, env, meta) do
    case Binding.binding_for(head, env) do
      %{type: {:Fn, _, _}} ->
        :ok

      %{type: {:infer, _}} ->
        :ok

      %{type: type} when type in [:Never, :Dynamic] ->
        :ok

      %{type: type} ->
        error("valor do tipo #{Type.format(type)} não pode ser chamado", meta)

      _ ->
        error("valor sem tipo de função não pode ser chamado", meta)
    end
  end
end
