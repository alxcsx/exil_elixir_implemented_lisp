defmodule Midfield.CallChecker do
  @moduledoc false

  alias Core.AST
  alias Core.AST.{Identifier, List}
  alias Core.Env
  alias Core.Infer
  alias Core.Type
  alias Midfield.{Binding, Gradual, TypeChecker}

  def check_simple_call(%List{} = node, head, args, env, _scope, meta) do
    with {:ok, [checked_head | checked_args], _} <- check_call_arguments(head, args, env),
         :ok <- check_callability(checked_head, env, meta),
         :ok <- check_arity(checked_head, length(args), env, meta) do
      binding = Binding.call_binding(checked_head, env)

      case Binding.function_signature(binding) do
        %{args: expected, result: result} = signature ->
          pairs = solver_pairs(checked_args, expected, signature, env, binding)

          case constrain_arguments(pairs, meta) do
            :ok ->
              if Infer.unresolved_negative?(
                   result,
                   Map.get(signature, :generic_variables, []),
                   :positive
                 ) do
                TypeChecker.error(
                  "variável de tipo sem solução no retorno de #{call_name(head)}",
                  meta
                )
              else
                args = narrow_call_arguments(checked_args, expected, signature, env, binding)

                with {:ok, narrowed_node, args} <- apply_type_predicate(node, args, signature) do
                  checked_call(narrowed_node, checked_head, args, result, env)
                end
              end

            {:error, {actual, required, detail}} ->
              TypeChecker.error(argument_error(head, actual, required, detail), meta)
          end

        _ ->
          case Infer.coalesce(binding.type) do
            :Dynamic ->
              check_dynamic_call(node, checked_head, checked_args, env)

            _ when is_tuple(binding.type) and elem(binding.type, 0) == :infer ->
              variable = binding.type
              types = Enum.map(checked_args, &Binding.binding_for(&1, env).type)
              result = Infer.fresh()

              case Infer.constrain(variable, {:Fn, types, result}) do
                :ok ->
                  {:ok,
                   %List{
                     node
                     | elements: [checked_head | checked_args],
                       meta: Map.put(meta, :result_type, result)
                   }, env}

                {:error, {a, b}} ->
                  TypeChecker.error(
                    "tipos incompatíveis #{Type.format(a)} e #{Type.format(b)}",
                    meta
                  )
              end

            _ ->
              {:ok,
               %List{
                 node
                 | elements: [checked_head | checked_args],
                   meta: Map.put(meta, :result_type, :Never)
               }, env}
          end
      end
    end
  end

  def check_solver_call(%List{} = node, head, args, env, meta) do
    with {:ok, [checked_head | checked_args], _} <- check_call_arguments(head, args, env) do
      actual = Binding.binding_for(checked_head, env).type

      if Infer.coalesce(actual) == :Dynamic do
        check_dynamic_call(node, checked_head, checked_args, env)
      else
        types = Enum.map(checked_args, &Binding.binding_for(&1, env).type)
        result = Infer.fresh()

        case with :ok <- Infer.check_call(actual, types, Map.get(meta, :line, "?")),
                  do: Infer.constrain(actual, {:Fn, types, result}) do
          :ok ->
            new_meta = Map.put(meta, :result_type, result)
            {:ok, %List{node | elements: [checked_head | checked_args], meta: new_meta}, env}

          {:error, {a, b}} ->
            TypeChecker.error("tipos incompatíveis #{Type.format(a)} e #{Type.format(b)}", meta)

          {:error, message} ->
            {:error, message}
        end
      end
    end
  end

  def check_composite_call(node, head, args, _members, :union, env, meta) do
    with {:ok, [checked_head | checked_args], _} <- check_call_arguments(head, args, env) do
      type = Binding.binding_for(checked_head, env).type

      members =
        case type do
          {:Union, members} -> members
          other -> [other]
        end

      call_union(node, head, checked_head, checked_args, members, env, meta)
    end
  end

  def check_composite_call(%List{} = node, head, args, members, :intersection, env, meta) do
    members =
      Enum.map(members, fn
        {:Fn, args, result} -> %{args: args, result: result}
        signature -> signature
      end)

    if Enum.any?(members, &(&1 == :Dynamic)) do
      with {:ok, [checked_head | checked_args], _} <- check_call_arguments(head, args, env) do
        check_dynamic_call(node, checked_head, checked_args, env)
      end
    else
      check_overloaded_call(node, head, args, members, env, meta)
    end
  end

  defp call_union(node, head, checked_head, args, members, env, meta) do
    dynamic = :Dynamic in members
    concrete = Enum.reject(members, &(&1 == :Dynamic))
    actual = Enum.map(args, &Binding.binding_for(&1, env).type)

    if Enum.all?(concrete, &match?({:Fn, params, _} when length(params) == length(args), &1)) do
      pairs = Enum.flat_map(concrete, fn {:Fn, params, _} -> Enum.zip(actual, params) end)

      case constrain_arguments(pairs, meta) do
        :ok ->
          targets =
            Enum.reduce(concrete, Elixir.List.duplicate(:Unknown, length(args)), fn {:Fn, params,
                                                                                     _},
                                                                                    acc ->
              Enum.zip_with(acc, params, &Type.meet/2)
            end)

          narrowed_args = narrow_call_arguments(args, targets, %{}, env, %{})

          if dynamic do
            check_dynamic_call(node, checked_head, narrowed_args, env)
          else
            result = Type.union(Enum.map(concrete, fn {:Fn, _, result} -> result end))
            checked_call(node, checked_head, narrowed_args, result, env)
          end

        {:error, {actual, required, detail}} ->
          TypeChecker.error(
            argument_error(head, actual, required, detail) <>
              " (argumentos incompatíveis com um membro da união)",
            meta
          )
      end
    else
      TypeChecker.error("valor não pode ser chamado: membros ou aridades incompatíveis", meta)
    end
  end

  defp check_overloaded_call(%List{} = node, head, args, members, env, meta) do
    valid =
      members != [] and
        Enum.all?(members, fn
          %{args: parameters} -> length(parameters) == length(args)
          _ -> false
        end)

    if valid do
      with {:ok, [checked_head | checked_args], _} <- check_call_arguments(head, args, env) do
        candidates = overload_candidates(checked_args, members, env, meta)

        gradual =
          Enum.any?(checked_args, &Gradual.gradual?(Binding.binding_for(&1, env).type)) or
            Enum.any?(members, fn %{args: params} -> Enum.any?(params, &Gradual.gradual?/1) end)

        case candidates do
          [{signature, pairs, _}] ->
            :ok = constrain_arguments(pairs, meta)

            narrowed_args =
              narrow_call_arguments(checked_args, signature.args, signature, env, %{})

            checked_call(node, checked_head, narrowed_args, signature.result, env)

          [_ | _] when gradual ->
            signatures = Enum.map(candidates, &elem(&1, 2))
            result = Type.union(Enum.map(signatures, &elem(&1, 2)))

            checked_call(
              node,
              Gradual.narrow_overload(checked_head, signatures),
              checked_args,
              result,
              env
            )

          [{signature, pairs, _} | _] ->
            :ok = constrain_arguments(pairs, meta)
            checked_call(node, checked_head, checked_args, signature.result, env)

          [] when gradual ->
            TypeChecker.error("argumentos incompatíveis com a sobrecarga", meta)

          [] ->
            case covered_overload_result(checked_args, members, env, meta) do
              {:ok, result} -> checked_call(node, checked_head, checked_args, result, env)
              :error -> TypeChecker.error("argumentos incompatíveis com a sobrecarga", meta)
            end
        end
      end
    else
      TypeChecker.error("valor não pode ser chamado: membros ou aridades incompatíveis", meta)
    end
  end

  defp overload_candidates(args, members, env, meta) do
    Enum.flat_map(members, fn member ->
      binding = %{type: {:Fn, member.args, member.result}, signature: member}
      %{signature: signature} = Binding.instantiate_binding(binding)
      pairs = solver_pairs(args, signature.args, signature, env, binding)

      Infer.probe(fn ->
        case constrain_arguments(pairs, meta) do
          :ok ->
            parameter_types = Enum.map(signature.args, &Gradual.runtime_parameter/1)
            result = Infer.runtime_type(signature.result)
            [{signature, pairs, {:Fn, parameter_types, result}}]

          {:error, _} ->
            []
        end
      end)
    end)
  end

  defp covered_overload_result(checked_args, members, env, meta) do
    combinations =
      checked_args
      |> Enum.map(&Infer.coalesce(Binding.binding_for(&1, env).type))
      |> argument_combinations()

    results =
      Enum.map(combinations, fn types ->
        Enum.find_value(members, fn member ->
          binding = %{type: {:Fn, member.args, member.result}, signature: member}
          %{signature: signature} = Binding.instantiate_binding(binding)
          pairs = Enum.zip(types, signature.args)

          Infer.probe(fn ->
            case constrain_arguments(pairs, meta) do
              :ok -> {:ok, Infer.coalesce(signature.result)}
              {:error, _} -> nil
            end
          end)
        end)
      end)

    if Enum.all?(results, &match?({:ok, _}, &1)) do
      {:ok, Type.union(Enum.map(results, fn {:ok, result} -> result end))}
    else
      :error
    end
  end

  defp argument_combinations([]), do: [[]]

  defp argument_combinations([type | rest]) do
    alternatives =
      case type do
        {:Union, types} -> types
        other -> [other]
      end

    for alternative <- alternatives, tail <- argument_combinations(rest), do: [alternative | tail]
  end

  defp check_call_arguments(head, args, env) do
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

  defp apply_type_predicate(node, args, %{predicate: {value_index, type_index}}) do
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
        TypeChecker.error("predicado de tipo espera um descritor de tipo", node.meta)
    end
  end

  defp apply_type_predicate(node, args, _signature), do: {:ok, node, args}

  def testable_type(type, meta) do
    case Type.testable(type) do
      {:ok, pattern} -> {:ok, pattern}
      :error -> TypeChecker.error("tipo não testável: #{Type.format(type)}", meta)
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

  defp checked_call(node, head, args, result, env) do
    {:ok, %{node | elements: [head | args], meta: Map.put(node.meta, :result_type, result)}, env}
  end

  defp check_dynamic_call(node, head, args, env) do
    target = {:Fn, Elixir.List.duplicate(:Dynamic, length(args)), :Dynamic}
    checked_call(node, Gradual.narrow_explicitly(head, :Dynamic, target), args, :Dynamic, env)
  end

  defp narrow_call_arguments(nodes, expected, signature, env, binding) do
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

  defp constrain_arguments([{actual, :Never}], %{exhaustiveness_check: true}) do
    if Infer.coalesce(actual, :negative) == :Never,
      do: :ok,
      else: {:error, {actual, :Never, {actual, :Never}}}
  end

  defp constrain_arguments(pairs, meta) do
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

  defp argument_error(%Identifier{name: name}, actual, :Never, _detail)
       when name in [:absurd, :"Prelude/absurd"],
       do:
         "argumento de absurd: esperado Never; tipos restantes: #{Type.format(Infer.describe(actual))}"

  defp argument_error(head, actual, required, {sub, super}) do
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

  defp solver_pairs(args, expected, signature, env, binding) do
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

  defp call_name(%Identifier{name: name}), do: name
  defp call_name(_head), do: "função"

  defp check_arity(%Identifier{name: name}, actual, env, meta) do
    case Binding.forward_binding(env, name) || Env.get_var(env, name) do
      %{arity: expected} when is_integer(expected) and expected != actual ->
        TypeChecker.error("#{name} espera #{expected} argumento(s), recebeu #{actual}", meta)

      %{arity: {:at_least, minimum}} when actual < minimum ->
        TypeChecker.error(
          "#{name} espera ao menos #{minimum} argumento(s), recebeu #{actual}",
          meta
        )

      _ ->
        :ok
    end
  end

  defp check_arity(%List{} = function, actual, env, meta) do
    case Binding.binding_for(function, env) do
      %{arity: expected} when is_integer(expected) and expected != actual ->
        TypeChecker.error(
          "função anônima espera #{expected} argumento(s), recebeu #{actual}",
          meta
        )

      %{arity: {:at_least, minimum}} when actual < minimum ->
        TypeChecker.error(
          "função anônima espera ao menos #{minimum} argumento(s), recebeu #{actual}",
          meta
        )

      _ ->
        :ok
    end
  end

  defp check_arity(_function, _actual, _env, _meta), do: :ok

  defp check_callability(head, env, meta) do
    case Binding.binding_for(head, env) do
      %{type: {:Fn, _, _}} ->
        :ok

      %{type: {:infer, _}} ->
        :ok

      %{type: type} when type in [:Never, :Dynamic] ->
        :ok

      %{type: type} ->
        TypeChecker.error("valor do tipo #{Type.format(type)} não pode ser chamado", meta)

      _ ->
        TypeChecker.error("valor sem tipo de função não pode ser chamado", meta)
    end
  end
end
