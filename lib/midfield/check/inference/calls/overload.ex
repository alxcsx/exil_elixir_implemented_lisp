defmodule Midfield.Check.Inference.Calls.Overload do
  @moduledoc false

  import Midfield.Diagnostics.Diagnostic, only: [error: 2]

  alias Core.AST.List
  alias Core.{Infer, Type}
  alias Midfield.Check.Gradual.Gradual
  alias Midfield.Check.Inference.Bindings.Binding
  alias Midfield.Check.Inference.Calls.Arguments

  def check(%List{} = node, head, args, members, env, meta) do
    members =
      Enum.map(members, fn
        {:Fn, args, result} -> %{args: args, result: result}
        signature -> signature
      end)

    if Enum.any?(members, &(&1 == :Dynamic)) do
      with {:ok, [checked_head | checked_args], _} <-
             Arguments.check_call_arguments(head, args, env) do
        Arguments.check_dynamic_call(node, checked_head, checked_args, env)
      end
    else
      check_overloaded_call(node, head, args, members, env, meta)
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
      with {:ok, [checked_head | checked_args], _} <-
             Arguments.check_call_arguments(head, args, env) do
        candidates = overload_candidates(checked_args, members, env, meta)

        gradual =
          Enum.any?(checked_args, &Gradual.gradual?(Binding.binding_for(&1, env).type)) or
            Enum.any?(members, fn %{args: params} -> Enum.any?(params, &Gradual.gradual?/1) end)

        resolve_overload(
          node,
          checked_head,
          checked_args,
          members,
          candidates,
          gradual,
          env,
          meta
        )
      end
    else
      error("valor não pode ser chamado: membros ou aridades incompatíveis", meta)
    end
  end

  defp resolve_overload(node, checked_head, checked_args, members, candidates, gradual, env, meta) do
    case candidates do
      [{signature, pairs, _}] ->
        :ok = Arguments.constrain_arguments(pairs, meta)

        narrowed_args =
          Arguments.narrow_call_arguments(checked_args, signature.args, signature, env, %{})

        Arguments.checked_call(node, checked_head, narrowed_args, signature.result, env)

      [_ | _] when gradual ->
        signatures = Enum.map(candidates, &elem(&1, 2))
        result = Type.union(Enum.map(signatures, &elem(&1, 2)))

        Arguments.checked_call(
          node,
          Gradual.narrow_overload(checked_head, signatures),
          checked_args,
          result,
          env
        )

      [{signature, pairs, _} | _] ->
        :ok = Arguments.constrain_arguments(pairs, meta)
        Arguments.checked_call(node, checked_head, checked_args, signature.result, env)

      [] when gradual ->
        error("argumentos incompatíveis com a sobrecarga", meta)

      [] ->
        case covered_overload_result(checked_args, members, env, meta) do
          {:ok, result} ->
            Arguments.checked_call(node, checked_head, checked_args, result, env)

          :error ->
            error("argumentos incompatíveis com a sobrecarga", meta)
        end
    end
  end

  defp overload_candidates(args, members, env, meta) do
    Enum.flat_map(members, fn member ->
      binding = %{type: {:Fn, member.args, member.result}, signature: member}
      %{signature: signature} = Binding.instantiate_binding(binding)
      pairs = Arguments.solver_pairs(args, signature.args, signature, env, binding)

      Infer.probe(fn ->
        case Arguments.constrain_arguments(pairs, meta) do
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
            case Arguments.constrain_arguments(pairs, meta) do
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
end
