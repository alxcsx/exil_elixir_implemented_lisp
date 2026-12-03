defmodule Midfield.Check.Inference.Calls.Call do
  @moduledoc """
  **Como decide o caminho?** Distingue assinatura simples, variável de inferência, união e interseção de funções.

  **O que registra?** O tipo de retorno no nó da chamada, além de eventuais anotações de predicado.
  """

  import Midfield.Diagnostics.Diagnostic, only: [error: 2]

  alias Core.AST.List
  alias Core.{Infer, Type}
  alias Midfield.Check.Inference.Bindings.Binding
  alias Midfield.Check.Inference.Calls.{Arguments, Narrowing, Overload, Union}
  alias Midfield.Check.Inference.Forms.TypeForms

  def check(node, head, args, env, meta) do
    case Binding.binding_for(head, env) do
      %{intrinsic: :previous} ->
        TypeForms.check_prev(node, env)

      %{type: {:Union, members}} ->
        Union.check(node, head, args, members, env, meta)

      %{type: {:Intersection, members}} ->
        Overload.check(node, head, args, members, env, meta)

      %{type: {:infer, _}} ->
        check_solver_call(node, head, args, env, meta)

      _ ->
        check_simple_call(node, head, args, env, meta)
    end
  end

  defp check_simple_call(%List{} = node, head, args, env, meta) do
    with {:ok, [checked_head | checked_args], _} <-
           Arguments.check_call_arguments(head, args, env),
         :ok <- Arguments.check_callability(checked_head, env, meta),
         :ok <- Arguments.check_arity(checked_head, length(args), env, meta) do
      binding = Binding.call_binding(checked_head, env)

      case Binding.function_signature(binding) do
        %{args: _, result: _} = signature ->
          check_signature_call(
            node,
            head,
            checked_head,
            checked_args,
            signature,
            binding,
            env,
            meta
          )

        _ ->
          check_unannotated_call(node, checked_head, checked_args, binding, env, meta)
      end
    end
  end

  defp check_signature_call(node, head, checked_head, checked_args, signature, binding, env, meta) do
    %{args: expected, result: result} = signature
    pairs = Arguments.solver_pairs(checked_args, expected, signature, env, binding)

    case Arguments.constrain_arguments(pairs, meta) do
      :ok ->
        if Infer.unresolved_negative?(
             result,
             Map.get(signature, :generic_variables, []),
             :positive
           ) do
          error(
            "variável de tipo sem solução no retorno de #{Arguments.call_name(head)}",
            meta
          )
        else
          with {:ok, narrowed_node, args} <-
                 Narrowing.apply_type_predicate(node, checked_args, signature) do
            Arguments.checked_call(narrowed_node, checked_head, args, result, env)
          end
        end

      {:error, {actual, required, detail}} ->
        error(Arguments.argument_error(head, actual, required, detail), meta)
    end
  end

  defp check_unannotated_call(%List{} = node, checked_head, checked_args, binding, env, meta) do
    case binding.type do
      {:infer, _} = variable ->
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
            error(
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

  defp check_solver_call(%List{} = node, head, args, env, meta) do
    with {:ok, [checked_head | checked_args], _} <-
           Arguments.check_call_arguments(head, args, env) do
      actual = Binding.binding_for(checked_head, env).type

      types = Enum.map(checked_args, &Binding.binding_for(&1, env).type)
      result = Infer.fresh()

      case with :ok <- Infer.check_call(actual, types, Map.get(meta, :line, "?")),
                do: Infer.constrain(actual, {:Fn, types, result}) do
        :ok ->
          new_meta = Map.put(meta, :result_type, result)
          {:ok, %List{node | elements: [checked_head | checked_args], meta: new_meta}, env}

        {:error, {a, b}} ->
          error("tipos incompatíveis #{Type.format(a)} e #{Type.format(b)}", meta)

        {:error, message} ->
          {:error, message}
      end
    end
  end
end
