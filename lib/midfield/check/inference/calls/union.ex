defmodule Midfield.Check.Inference.Calls.Union do
  @moduledoc false

  import Midfield.Diagnostics.Diagnostic, only: [error: 2]

  alias Core.Type
  alias Midfield.Check.Inference.Bindings.Binding
  alias Midfield.Check.Inference.Calls.Arguments

  def check(node, head, args, _members, env, meta) do
    with {:ok, [checked_head | checked_args], _} <-
           Arguments.check_call_arguments(head, args, env) do
      type = Binding.binding_for(checked_head, env).type

      members =
        case type do
          {:Union, members} -> members
          other -> [other]
        end

      call_union(node, head, checked_head, checked_args, members, env, meta)
    end
  end

  defp call_union(node, head, checked_head, args, members, env, meta) do
    dynamic = :Dynamic in members
    concrete = Enum.reject(members, &(&1 == :Dynamic))
    actual = Enum.map(args, &Binding.binding_for(&1, env).type)

    if Enum.all?(concrete, &match?({:Fn, params, _} when length(params) == length(args), &1)) do
      pairs = Enum.flat_map(concrete, fn {:Fn, params, _} -> Enum.zip(actual, params) end)

      case Arguments.constrain_arguments(pairs, meta) do
        :ok ->
          targets =
            Enum.reduce(concrete, Elixir.List.duplicate(:Unknown, length(args)), fn {:Fn, params,
                                                                                     _},
                                                                                    acc ->
              Enum.zip_with(acc, params, &Type.meet/2)
            end)

          narrowed_args = Arguments.narrow_call_arguments(args, targets, %{}, env, %{})

          if dynamic do
            Arguments.check_dynamic_call(node, checked_head, narrowed_args, env)
          else
            result = Type.union(Enum.map(concrete, fn {:Fn, _, result} -> result end))
            Arguments.checked_call(node, checked_head, narrowed_args, result, env)
          end

        {:error, {actual, required, detail}} ->
          error(
            Arguments.argument_error(head, actual, required, detail) <>
              " (argumentos incompatíveis com um membro da união)",
            meta
          )
      end
    else
      error("valor não pode ser chamado: membros ou aridades incompatíveis", meta)
    end
  end
end
