defmodule Midfield.Check.Inference.Forms.Literal do
  @moduledoc """
  **O que verifica em uma coleção?** Percorre os elementos da tupla ou as chaves e valores do mapa.

  **Como registra um identificador?** Anota o vínculo encontrado no ambiente e marca referências adiantadas quando necessário.
  """

  import Midfield.Diagnostics.Diagnostic, only: [error: 2]

  alias Core.{AST, Env}
  alias Core.AST.{Identifier, List, Tuple}
  alias Midfield.Check.Inference.Bindings.Binding
  alias Midfield.Check.TypeChecker
  alias Midfield.Constants.Language

  @special_forms Language.special_forms()

  def check(%List{elements: []} = node, env), do: {:ok, node, env}

  def check(%Tuple{elements: elements} = node, env) do
    with {:ok, rewritten, _} <- TypeChecker.check_sequence(elements, env, :expression) do
      {:ok, %Tuple{node | elements: rewritten}, env}
    end
  end

  def check(%AST.Map{pairs: pairs} = node, env) do
    Enum.reduce_while(pairs, {:ok, []}, fn {key, value}, {:ok, acc} ->
      with {:ok, rk, _} <- TypeChecker.check(key, env, :expression),
           {:ok, rv, _} <- TypeChecker.check(value, env, :expression) do
        {:cont, {:ok, [{rk, rv} | acc]}}
      else
        {:error, _} = err -> {:halt, err}
      end
    end)
    |> case do
      {:ok, reversed} -> {:ok, %AST.Map{node | pairs: Enum.reverse(reversed)}, env}
      error -> error
    end
  end

  def check(%Identifier{module: module, name: name, meta: meta} = node, env) do
    forward = Binding.forward_binding(env, node)
    binding = Env.get_var(env, node)

    cond do
      is_nil(module) and name in @special_forms ->
        error("identificador não declarado: #{name}", meta)

      forward ->
        binding = Binding.instantiate_binding(forward)

        new_meta =
          meta
          |> Map.put(:checked_binding, binding)
          |> Map.put(:forward_definition, {env.current_module, name})

        {:ok, %{node | meta: new_meta}, env}

      is_nil(module) and env.defining == name and is_nil(Env.lookup(env, :vars, name)) ->
        error("identificador não declarado: #{name}", meta)

      is_nil(module) and Binding.pending_local_spec?(env, name) ->
        error("identificador usado antes da definição: #{name}", meta)

      binding in [nil, :previous] ->
        error("identificador não declarado: #{Identifier.text(node)}", meta)

      true ->
        instantiated = Binding.instantiate_binding(binding)
        {:ok, %{node | meta: Map.put(meta, :checked_binding, instantiated)}, env}
    end
  end

  def check(%AST.Literal{} = node, env), do: {:ok, node, env}
end
