defmodule Midfield.Check.TypeChecker do
  @moduledoc """
  Coordena a verificação de tipos de módulos, declarações e expressões normalizadas.
  Recebe AST e `Core.Env`; devolve `{:ok, ast_tipada, env}` ou diagnóstico de erro.
  """

  import Midfield.Diagnostics.Diagnostic, only: [error: 2]

  alias Core.{AST, Env}
  alias Core.AST.{Identifier, List, Tuple}
  alias Midfield.Check.Annotations.SignatureParser
  alias Midfield.Check.Declarations.ForwardSignatures
  alias Midfield.Check.{DefinitionReadiness, RuntimeSignature}
  alias Midfield.Check.Inference.Bindings.Binding
  alias Midfield.Check.Inference.Calls.{Call, Narrowing}
  alias Midfield.Check.Inference.Forms.{Def, DefType, Ffi, Fn, If, Let, Literal, TypeForms}
  alias Midfield.Constants.{Bindings, Language}
  alias Midfield.Diagnostics.Diagnostic

  @ffi_forms Language.ffi_forms()

  @special_forms Language.special_forms()

  def run(%AST.Module{} = module, env) do
    forward_env = ForwardSignatures.collect_forward_signatures(module.body, env)

    with {:ok, checked_forms, checked_env} <- check_module_forms(module.body, forward_env) do
      {:ok,
       %AST.Module{module | body: Enum.map(checked_forms, &RuntimeSignature.runtime_signature/1)},
       %{checked_env | forward_signatures: env.forward_signatures}}
    else
      {:error, message} -> {:error, Diagnostic.with_file(message, env)}
    end
  end

  def run(ast, env) do
    with {:ok, rewritten, checked_env} <- check_module_form(ast, env) do
      {:ok, RuntimeSignature.runtime_signature(rewritten), checked_env}
    else
      {:error, message} -> {:error, Diagnostic.with_file(message, env)}
    end
  end

  @doc false
  def check_macro_body(forms, parameters, env) do
    bindings = Enum.map(parameters, fn _ -> Bindings.unknown_binding() end)

    with {:ok, fn_env} <- Binding.bind_param_types(parameters, bindings, Env.new(env)),
         {:ok, checked, _} <- check_sequence(forms, fn_env, :local) do
      {:ok, Enum.map(checked, &RuntimeSignature.runtime_signature/1)}
    end
  end

  def check(
        %List{
          elements: [%Identifier{module: nil, name: :"def-type"}, %Identifier{module: nil}, _]
        } = node,
        env,
        :module
      ),
      do: DefType.check_def_type(node, env)

  def check(%List{elements: [%Identifier{module: nil, name: :def} | _]} = node, env, scope),
    do: Def.check_def(node, env, scope)

  def check(
        %List{elements: [%Identifier{module: nil, name: :fn}, %Tuple{} | _]} = node,
        env,
        _scope
      ),
      do: Fn.check(node, env)

  def check(
        %List{elements: [%Identifier{module: nil, name: :let}, %Tuple{} | _]} = node,
        env,
        _scope
      ),
      do: Let.check(node, env)

  def check(%List{elements: [%Identifier{module: nil, name: :if} | _]} = node, env, _scope),
    do: If.check(node, env)

  def check(%List{elements: [%Identifier{module: nil, name: :as} | _]} = node, env, _scope),
    do: TypeForms.check_as(node, env)

  def check(%List{elements: [%Identifier{module: nil, name: :"type-of"}, _]} = node, env, _scope),
    do: TypeForms.check_type_literal(node, env)

  def check(%List{elements: [%Identifier{module: nil, name: name} | _]} = node, env, _scope)
      when name in @ffi_forms,
      do: Ffi.check_ffi(node, env)

  def check(%List{elements: [%Identifier{module: nil, name: :"<:"} | _]} = node, env, _scope),
    do: TypeForms.check_subtype(node, env)

  def check(%List{elements: [%Identifier{module: nil, name: name} | _]} = node, _env, _scope)
      when name in @special_forms,
      do: error("forma especial inválida: #{name}", node.meta)

  def check(%List{elements: [head | args], meta: meta} = node, env, _scope),
    do: Call.check(node, head, args, env, meta)

  def check(%AST.Module{meta: meta}, _env, _scope),
    do: error("sequência de formas de macro só é permitida no topo do módulo", meta)

  def check(node, env, _scope), do: Literal.check(node, env)

  def check_sequence(forms, env, scope) do
    Enum.reduce_while(forms, {:ok, [], env}, fn form, {:ok, acc, current_env} ->
      case check(form, current_env, scope) do
        {:ok, rewritten, next_env} ->
          {:cont, {:ok, [rewritten | acc], Narrowing.continuation_env(rewritten, next_env)}}

        {:error, _} = error ->
          {:halt, error}
      end
    end)
    |> case do
      {:ok, reversed, final_env} -> {:ok, Enum.reverse(reversed), final_env}
      error -> error
    end
  end

  defp check_module_forms([], env), do: {:ok, [], env}

  defp check_module_forms(
         [%List{elements: [%Identifier{module: nil, name: :spec} | _]} = spec | rest],
         env
       ) do
    with {:ok, name, declared_type} <- SignatureParser.read_spec(spec, env),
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
end
