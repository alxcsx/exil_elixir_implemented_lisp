defmodule Midfield.Check.RuntimeSignature do
  @moduledoc false

  alias Core.{AST, Infer}
  alias Core.AST.{List, Tuple}

  def runtime_signature(%List{elements: elements, meta: meta} = node) do
    meta =
      Enum.reduce([:function_signature, :inferred_signature], meta, fn key, acc ->
        case acc[key] do
          %{args: args, result: result} = signature ->
            Map.put(
              acc,
              key,
              signature
              |> Map.put(:runtime_args, Enum.map(args, &Infer.runtime_type(&1, :negative)))
              |> Map.put_new_lazy(:display_type, fn -> Infer.describe({:Fn, args, result}) end)
            )

          _ ->
            acc
        end
      end)

    meta =
      case meta do
        %{overload_variants: variants} ->
          Map.put(meta, :overload_variants, Enum.map(variants, &runtime_signature/1))

        _ ->
          meta
      end

    %{node | elements: Enum.map(elements, &runtime_signature/1), meta: meta}
  end

  def runtime_signature(%Tuple{elements: elements} = node),
    do: %{node | elements: Enum.map(elements, &runtime_signature/1)}

  def runtime_signature(%AST.Map{pairs: pairs} = node),
    do: %{
      node
      | pairs: Enum.map(pairs, fn {k, v} -> {runtime_signature(k), runtime_signature(v)} end)
    }

  def runtime_signature(node), do: node
end
