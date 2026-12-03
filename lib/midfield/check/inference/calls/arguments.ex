defmodule Midfield.Check.Inference.Calls.Arguments do
  @moduledoc """
  **O que é passado ao solver?** Pares entre os tipos observados e exigidos, incluindo os parâmetros variádicos.

  **Como reporta conflitos?** Usa o nome da chamada e os tipos envolvidos, com o contexto do parâmetro quando disponível.
  """

  import Midfield.Diagnostics.Diagnostic, only: [error: 2]

  alias Core.AST.{Identifier, List}
  alias Core.{Env, Infer, Type}
  alias Midfield.Check.Inference.Bindings.{Binding, Ffi}
  alias Midfield.Check.TypeChecker

  def check_call_arguments(head, args, env) do
    with {:ok, checked_head, _} <- TypeChecker.check(head, env, :expression) do
      Enum.reduce_while(args, {:ok, [checked_head], env}, fn arg, {:ok, checked, current_env} ->
        case TypeChecker.check(arg, current_env, :expression) do
          {:ok, rewritten, next_env} -> {:cont, {:ok, checked ++ [rewritten], next_env}}
          {:error, _} = error -> {:halt, error}
        end
      end)
    end
  end

  def checked_call(node, head, args, result, env) do
    {:ok, %{node | elements: [head | args], meta: Map.put(node.meta, :result_type, result)}, env}
  end

  def constrain_arguments([{actual, :Never}], %{exhaustiveness_check: true}) do
    if Infer.coalesce(actual, :negative) == :Never,
      do: :ok,
      else: {:error, {actual, :Never, {actual, :Never}}}
  end

  def constrain_arguments(pairs, meta) do
    Enum.reduce_while(pairs, :ok, fn {actual, required}, :ok ->
      if match?({:Fn, _, _}, required), do: Infer.note_use(actual, Map.get(meta, :line, "?"))

      case Infer.constrain(actual, required) do
        :ok -> {:cont, :ok}
        {:error, detail} -> {:halt, {:error, {actual, required, detail}}}
      end
    end)
  end

  def argument_error(%Identifier{module: module, name: :absurd}, actual, :Never, _detail)
      when module in [nil, :Prelude],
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
        &Ffi.unwrap_ffi_argument(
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

  def call_name(%Identifier{} = identifier), do: Identifier.text(identifier)

  def call_name(_head), do: "função"

  def check_arity(%Identifier{} = identifier, actual, env, meta) do
    name = Identifier.text(identifier)

    case Binding.forward_binding(env, identifier) || Env.get_var(env, identifier) do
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

      %{type: :Never} ->
        :ok

      %{type: type} ->
        error("valor do tipo #{Type.format(type)} não pode ser chamado", meta)

      _ ->
        error("valor sem tipo de função não pode ser chamado", meta)
    end
  end
end
