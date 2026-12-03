defmodule Midfield.Check.Inference.Calls.Overload do
  @moduledoc """
  **Como escolhe uma assinatura?** Testa candidatas sem manter suas restrições e aplica a primeira compatível.

  **E quando nenhuma aceita a união inteira?** Verifica quais assinaturas cobrem as combinações das alternativas dos argumentos.
  """

  import Midfield.Diagnostics.Diagnostic, only: [error: 2]

  alias Core.AST.List
  alias Core.{Infer, Type}
  alias Midfield.Check.Inference.Bindings.Binding
  alias Midfield.Check.Inference.Calls.Arguments

  def check(%List{} = node, head, args, members, env, meta) do
    members =
      Enum.map(members, fn
        {:Fn, args, result} -> %{args: args, result: result}
        signature -> signature
      end)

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

        resolve_overload(
          node,
          checked_head,
          checked_args,
          members,
          candidates,
          env,
          meta
        )
      end
    else
      error("valor não pode ser chamado: membros ou aridades incompatíveis", meta)
    end
  end

  defp resolve_overload(node, checked_head, checked_args, members, candidates, env, meta) do
    case candidates do
      [{signature, pairs} | _] ->
        :ok = Arguments.constrain_arguments(pairs, meta)
        Arguments.checked_call(node, checked_head, checked_args, signature.result, env)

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
            [{signature, pairs}]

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
