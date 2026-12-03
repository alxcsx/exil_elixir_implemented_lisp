defmodule Midfield.Check.Inference.Forms.TypeForms do
  @moduledoc """
  **Como trata `type-of` e `<:`?** Converte anotações em descritores e resolve comparações estáticas quando possível.

  **O que faz `as`?** Confere o tipo indicado e o registra como tipo estático da expressão.

  **Por que trata `Type/prev` durante a checagem?** O vínculo resolvido precisa selecionar a definição imediatamente anterior à redefinição.
  """

  import Midfield.Diagnostics.Diagnostic, only: [error: 2]

  alias Core.{AST, Env, Infer, Type}
  alias Core.AST.{Identifier, List}
  alias Midfield.Check.Annotations.TypeParser
  alias Midfield.Check.Inference.Bindings.Binding
  alias Midfield.Check.TypeChecker
  alias Midfield.Constants.Language

  @primitive_types Language.primitive_types()
  @type_operators Language.type_operators()

  def check_type_literal(
        %List{elements: [%Identifier{module: nil, name: :"type-of"}, type], meta: meta},
        env
      ) do
    with {:ok, parsed} <- TypeParser.parse_type(type, env) do
      {:ok, %AST.Literal{type: :Type, value: parsed, meta: meta}, env}
    end
  end

  def check_as(
        %List{elements: [head, value, annotation], meta: meta} = node,
        env
      ) do
    with {:ok, expected} <- TypeParser.parse_type(annotation, env),
         {:ok, rewritten, next_env} <- TypeChecker.check(value, env, :expression) do
      actual = Binding.binding_for(rewritten, next_env).type

      case Infer.constrain(actual, expected) do
        :ok ->
          {:ok,
           %{
             node
             | elements: [head, rewritten, annotation],
               meta: Map.put(meta, :result_type, expected)
           }, next_env}

        {:error, _} ->
          actual_described = Infer.describe(actual)
          remaining = Type.subtract(actual_described, expected)

          detail =
            if remaining != actual_described and remaining != :Never,
              do: "; tipos restantes: #{Type.format(remaining)}",
              else: ""

          error(
            "as exige #{Type.format(expected)}, recebeu #{Type.format(actual_described)}#{detail}",
            meta
          )
      end
    end
  end

  def check_as(%List{meta: meta}, _env), do: error("as espera uma expressão e um tipo", meta)

  def check_subtype(
        %List{elements: [%Identifier{module: nil, name: :"<:"}, type1, type2], meta: meta},
        env
      ) do
    res1 = resolve_type_operand(type1, env)
    res2 = resolve_type_operand(type2, env)

    case {res1, res2} do
      {{:static, parsed1}, {:static, parsed2}} ->
        result = Type.subtype?(parsed1, parsed2)
        {:ok, %AST.Literal{type: :Key, value: result, meta: meta}, env}

      {{:error, _} = error, _} ->
        error

      {_, {:error, _} = error} ->
        error

      {operand1, operand2} ->
        {rewritten1, env1} = to_runtime_operand(operand1, meta, env)
        {rewritten2, env2} = to_runtime_operand(operand2, meta, env1)

        ffi_node = %List{
          elements: [
            %Identifier{name: :_unsafe_ffi, meta: meta},
            %AST.Literal{type: :Key, value: :"Elixir.Core.Type", meta: meta},
            %AST.Literal{type: :Key, value: :subtype?, meta: meta},
            %AST.Literal{type: :Int, value: 2, meta: meta}
          ],
          meta: meta
        }

        call_node = %List{
          elements: [ffi_node, rewritten1, rewritten2],
          meta: Map.put(meta, :result_type, {:Union, [{:Symbol, true}, {:Symbol, false}]})
        }

        {:ok, call_node, env2}
    end
  end

  def check_subtype(
        %List{elements: [%Identifier{module: nil, name: :"<:"} | _], meta: meta},
        _env
      ) do
    error("<: espera exatamente 2 argumentos", meta)
  end

  # A definição anterior depende da posição da declaração, conhecida na checagem.
  def check_prev(
        %List{elements: [_, %Identifier{module: nil, name: name}], meta: meta} =
          node,
        env
      ) do
    case Map.fetch(env.prev_bindings, {:var, name}) do
      {:ok, binding} ->
        instantiated = Binding.instantiate_binding(binding)

        {:ok,
         %{
           node
           | meta: Map.merge(meta, %{checked_binding: instantiated, previous_definition: name})
         }, env}

      :error ->
        error("sem definição anterior para #{name}", meta)
    end
  end

  def check_prev(%List{meta: meta}, _env) do
    error("Type/prev espera um identificador", meta)
  end

  defp resolve_type_operand(node, env) do
    case TypeParser.parse_type(node, env) do
      {:ok, parsed} ->
        {:static, parsed}

      {:error, reason} ->
        case node do
          %Identifier{} ->
            if Env.has_var?(env, node) do
              runtime_type_operand(node, env)
            else
              {:error, reason}
            end

          %List{elements: [%Identifier{module: nil, name: name} | _]}
          when name in @type_operators or name in @primitive_types ->
            {:error, reason}

          %List{elements: [%Identifier{} = head | _]} ->
            if Env.has_type?(env, head) do
              {:error, reason}
            else
              runtime_type_operand(node, env)
            end

          _ ->
            runtime_type_operand(node, env)
        end
    end
  end

  defp runtime_type_operand(node, env) do
    with {:ok, rewritten, next_env} <- TypeChecker.check(node, env, :expression),
         do: {:runtime, rewritten, next_env}
  end

  defp to_runtime_operand({:static, parsed}, meta, env) do
    {%AST.Literal{type: :Type, value: parsed, meta: meta}, env}
  end

  defp to_runtime_operand({:runtime, rewritten, new_env}, _meta, _env) do
    {rewritten, new_env}
  end
end
