defmodule Midfield.TypeChecker do
  @moduledoc "Valida identificadores, aridades e assinaturas de funções na AST expandida."

  import Midfield.Diagnostic, only: [error: 2]

  alias Core.AST
  alias Core.AST.{Identifier, List, Tuple}
  alias Core.Env
  alias Core.Infer

  alias Midfield.{
    Binding,
    CallChecker,
    Checker,
    DeclarationChecker,
    DefinitionReadiness,
    Diagnostic,
    Language,
    TypeParser
  }

  @special_forms Language.special_forms()

  defdelegate collect_forward_signatures(forms, env), to: DeclarationChecker
  defdelegate prepare_declaration(form, env), to: DeclarationChecker

  def run(%AST.Module{} = module, env) do
    forward_env = collect_forward_signatures(module.body, env)

    with {:ok, checked_forms, checked_env} <- check_module_forms(module.body, forward_env) do
      {:ok, %AST.Module{module | body: Enum.map(checked_forms, &runtime_signature/1)},
       %{checked_env | forward_signatures: env.forward_signatures}}
    else
      {:error, message} -> {:error, Diagnostic.with_file(message, env)}
    end
  end

  def run(ast, env) do
    with {:ok, rewritten, checked_env} <- check_module_form(ast, env) do
      {:ok, runtime_signature(rewritten), checked_env}
    else
      {:error, message} -> {:error, Diagnostic.with_file(message, env)}
    end
  end

  @doc false
  def check_macro_body(forms, parameters, env) do
    bindings = Enum.map(parameters, fn _ -> Binding.unknown_binding() end)

    with {:ok, fn_env} <- Binding.bind_param_types(parameters, bindings, Env.new(env)),
         {:ok, checked, _} <- check_sequence(forms, fn_env, :local) do
      {:ok, Enum.map(checked, &runtime_signature/1)}
    end
  end

  def check(
        %List{elements: [%Identifier{name: :"def-type"}, %Identifier{}, _]} = node,
        env,
        :module
      ),
      do: Checker.Module.check_def_type(node, env)

  def check(%List{elements: [%Identifier{name: :def} | _]} = node, env, scope),
    do: Checker.Module.check_def(node, env, scope)

  def check(%List{elements: [%Identifier{name: :fn}, %Tuple{} | _]} = node, env, _scope),
    do: Checker.Fn.check(node, env)

  def check(%List{elements: [%Identifier{name: :let}, %Tuple{} | _]} = node, env, _scope),
    do: Checker.Let.check(node, env)

  def check(%List{elements: [%Identifier{name: :if} | _]} = node, env, _scope),
    do: Checker.Conditional.check(node, env)

  def check(%List{elements: [%Identifier{name: :_type}, _]} = node, env, _scope),
    do: Checker.TypeForms.check_type_literal(node, env)

  def check(%List{elements: [%Identifier{name: name} | _]} = node, env, _scope)
      when name in [:_ffi, :_unsafe_ffi],
      do: Checker.TypeForms.check_ffi(node, env)

  def check(%List{elements: [%Identifier{name: :"<:"} | _]} = node, env, scope),
    do: Checker.TypeForms.check_subtype(node, env, scope)

  def check(%List{elements: [%Identifier{name: :"Type/prev"} | _]} = node, env, _scope),
    do: Checker.TypeForms.check_prev(node, env)

  def check(%List{elements: [%Identifier{name: name} | _]} = node, _env, _scope)
      when name in @special_forms,
      do: error("forma especial inválida: #{name}", node.meta)

  def check(%List{elements: [head | args], meta: meta} = node, env, scope),
    do: check_call(node, head, args, env, scope, meta)

  def check(node, env, _scope), do: Checker.Literal.check(node, env)

  def check_sequence(forms, env, scope) do
    Enum.reduce_while(forms, {:ok, [], env}, fn form, {:ok, acc, current_env} ->
      case check(form, current_env, scope) do
        {:ok, rewritten, next_env} ->
          {:cont,
           {:ok, [rewritten | acc], Checker.Conditional.continuation_env(rewritten, next_env)}}

        {:error, _} = error ->
          {:halt, error}
      end
    end)
    |> case do
      {:ok, reversed, final_env} -> {:ok, Enum.reverse(reversed), final_env}
      error -> error
    end
  end

  defp check_call(node, head, args, env, scope, meta) do
    case Binding.binding_for(head, env).type do
      {:Union, members} ->
        CallChecker.check_composite_call(node, head, args, members, :union, env, meta)

      {:Intersection, members} ->
        CallChecker.check_composite_call(node, head, args, members, :intersection, env, meta)

      {:infer, _} ->
        CallChecker.check_solver_call(node, head, args, env, meta)

      _ ->
        CallChecker.check_simple_call(node, head, args, env, scope, meta)
    end
  end

  defp check_module_forms([], env), do: {:ok, [], env}

  defp check_module_forms([%List{elements: [%Identifier{name: :spec} | _]} = spec | rest], env) do
    with {:ok, name, declared_type} <- TypeParser.read_spec(spec, env),
         {:ok, checked_rest, final_env} <-
           check_module_forms(rest, Env.put_type(env, {:spec, name}, declared_type)) do
      {:ok, checked_rest, final_env}
    end
  end

  defp check_module_forms([form | rest], env) do
    with {:ok, rewritten, next_env} <- check_module_form(form, env),
         {:ok, checked_rest, final_env} <- check_module_forms(rest, next_env) do
      items = if is_nil(rewritten), do: checked_rest, else: [rewritten | checked_rest]
      {:ok, items, final_env}
    end
  end

  defp check_module_form(form, env) do
    with {:ok, rewritten, checked_env} <- check(form, env, :module),
         :ok <- DefinitionReadiness.check_form(rewritten, env) do
      {:ok, rewritten, checked_env}
    end
  end

  defp runtime_signature(%List{elements: elements, meta: meta} = node) do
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

  defp runtime_signature(%Tuple{elements: elements} = node),
    do: %{node | elements: Enum.map(elements, &runtime_signature/1)}

  defp runtime_signature(%AST.Map{pairs: pairs} = node),
    do: %{
      node
      | pairs: Enum.map(pairs, fn {k, v} -> {runtime_signature(k), runtime_signature(v)} end)
    }

  defp runtime_signature(node), do: node
end
