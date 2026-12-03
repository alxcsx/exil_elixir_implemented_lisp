defmodule Midfield.Check.Inference.Calls.Union do
  @moduledoc """
  **Quando a chamada é válida?** Quando todos os membros são funções de aridade compatível e aceitam os argumentos.

  **Qual é o retorno?** A união dos tipos de resultado de todos os membros.
  """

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
    actual = Enum.map(args, &Binding.binding_for(&1, env).type)

    if Enum.all?(members, &match?({:Fn, params, _} when length(params) == length(args), &1)) do
      pairs = Enum.flat_map(members, fn {:Fn, params, _} -> Enum.zip(actual, params) end)

      case Arguments.constrain_arguments(pairs, meta) do
        :ok ->
          result = Type.union(Enum.map(members, fn {:Fn, _, result} -> result end))
          Arguments.checked_call(node, checked_head, args, result, env)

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
