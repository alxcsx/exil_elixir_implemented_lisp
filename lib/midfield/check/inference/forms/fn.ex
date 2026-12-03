defmodule Midfield.Check.Inference.Forms.Fn do
  @moduledoc """
  **Como inicia a inferência?** Cria variáveis para os parâmetros e os registra no escopo do corpo.

  **O que anota?** A assinatura de parâmetros e resultado, incluindo a posição variádica quando houver.
  """

  alias Core.AST.{Identifier, List, Tuple}
  alias Core.{Env, Infer}
  alias Midfield.Check.Inference.Bindings.Binding
  alias Midfield.Check.TypeChecker

  def check(
        %List{
          elements: [%Identifier{module: nil, name: :fn} = head, %Tuple{} = params_tuple | body]
        } = node,
        env
      ) do
    parameter_types =
      Enum.with_index(params_tuple.elements)
      |> Enum.map(fn {_, index} ->
        variable = Infer.fresh()
        if params_tuple.meta[:variadic] == index, do: {:List, variable}, else: variable
      end)

    bindings = Enum.map(parameter_types, &%{type: &1, arity: :unknown})

    with {:ok, fn_env} <- Binding.bind_param_types(params_tuple.elements, bindings, Env.new(env)),
         {:ok, rewritten_body, _} <- TypeChecker.check_sequence(body, fn_env, :local),
         {:ok, signature} <-
           Binding.infer_fn_signature(params_tuple.elements, rewritten_body, fn_env) do
      signature =
        if is_integer(params_tuple.meta[:variadic]),
          do: Map.put(signature, :variadic_fixed, params_tuple.meta[:variadic]),
          else: signature

      {:ok,
       %List{
         node
         | elements: [head, params_tuple | rewritten_body],
           meta: Map.put(node.meta, :inferred_signature, signature)
       }, env}
    end
  end
end
