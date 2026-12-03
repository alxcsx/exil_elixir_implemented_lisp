defmodule Midfield.DeclarationChecker do
  @moduledoc false

  import Midfield.Diagnostic, only: [error: 2]

  alias Core.AST.{Identifier, List, Tuple}
  alias Core.Env
  alias Core.Infer
  alias Core.Type
  alias Midfield.{Binding, Gradual, TypeChecker, TypeParser}

  def collect_forward_signatures(forms, env) do
    {signatures, _} =
      Enum.reduce(forms, {%{}, env}, fn
        %List{elements: [%Identifier{name: name} | _]} = form, {sigs, current}
        when name in [:spec, :"def-type"] ->
          case prepare_declaration(form, current) do
            {:ok, _, next} -> {sigs, next}
            _ -> {sigs, current}
          end

        %List{elements: [%Identifier{name: :def}, %Identifier{name: name}, value]},
        {sigs, current} ->
          sigs =
            if not Map.has_key?(sigs, name) and
                 match?(%List{elements: [%Identifier{name: :fn} | _]}, value) do
              signature = Env.get_module_type(current, {:spec, name})

              if signature != nil and
                   Enum.all?(
                     TypeParser.spec_members(signature),
                     &is_integer(TypeParser.spec_arity(&1))
                   ) do
                Map.put(sigs, name, signature)
              else
                sigs
              end
            else
              sigs
            end

          {sigs, Env.delete_type(current, {:spec, name})}

        _, acc ->
          acc
      end)

    %{env | forward_signatures: signatures}
  end

  def prepare_declaration(%List{elements: [%Identifier{name: :spec} | _]} = form, env) do
    with {:ok, name, type} <- TypeParser.read_spec(form, env) do
      {:ok, nil, Env.put_type(env, {:spec, name}, type)}
    end
  end

  def prepare_declaration(%List{elements: [%Identifier{name: name} | _]} = form, env)
      when name in [:"def-type", :def],
      do: TypeChecker.run(form, env)

  def prepare_declaration(_form, env), do: {:ok, nil, env}

  def check_definition_value(value, env, signature, name, meta) do
    with {:ok, checked, env} <- check_declared_value(value, env, signature, meta) do
      {:ok, annotate_foreign_contract(checked, signature, name), env}
    end
  end

  defp annotate_foreign_contract(
         %List{elements: [%Identifier{name: form} | _]} = node,
         signature,
         name
       )
       when form in [:_ffi, :_unsafe_ffi],
       do: %{node | meta: Map.merge(node.meta, %{ffi_signature: signature, ffi_name: name})}

  defp annotate_foreign_contract(node, _signature, _name), do: node

  defp check_declared_value(value, env, {:Intersection, members}, meta) do
    if Enum.all?(members, &is_integer(TypeParser.spec_arity(&1))) do
      check_overload_definition(value, env, members, meta)
    else
      check_declared_expression(value, env, {:Intersection, members}, meta)
    end
  end

  defp check_declared_value(value, env, nil, _meta),
    do: TypeChecker.check(value, env, :expression)

  defp check_declared_value(
         %List{elements: [%Identifier{name: name} | _]} = value,
         env,
         expected,
         meta
       )
       when name in [:_ffi, :_unsafe_ffi],
       do: check_declared_ffi(value, env, expected, meta)

  defp check_declared_value(
         %List{
           elements: [
             %Identifier{name: :fn},
             %Tuple{} | _
           ]
         } = node,
         env,
         %{args: _, result: _} = signature,
         meta
       ),
       do: check_declared_fn(node, env, signature, meta)

  defp check_declared_value(value, env, %{args: args, result: result}, meta) do
    expected = {:Fn, args, result}

    with {:ok, checked, _} <- TypeChecker.check(value, env, :expression) do
      actual = Binding.binding_for(checked, env).type

      if Gradual.gradual?(actual) and Gradual.constrain(actual, expected) == :ok,
        do: {:ok, Gradual.narrow(checked, actual, expected), env},
        else: error("spec de função requer um valor fn", meta)
    end
  end

  defp check_declared_value(value, env, expected, meta),
    do: check_declared_expression(value, env, expected, meta)

  defp check_declared_ffi(
         %List{elements: [%Identifier{name: name} | _]} = value,
         env,
         %{args: argument_types},
         meta
       ) do
    public_name = Binding.public_ffi_name(name)

    case Binding.ffi_target(value) do
      {:ok, _, _, arity} when arity == length(argument_types) ->
        {:ok, value, env}

      {:ok, _, _, _} ->
        error(
          "quantidade de parâmetros não corresponde à aridade do #{public_name}",
          meta
        )

      :error ->
        Binding.invalid_ffi(public_name, meta)
    end
  end

  defp check_declared_ffi(value, env, {:Fn, args, result}, meta),
    do: check_declared_ffi(value, env, %{args: args, result: result}, meta)

  defp check_declared_ffi(_value, _env, _type, meta),
    do: error("spec de FFI exige uma assinatura de função", meta)

  defp check_declared_fn(
         %List{
           elements: [
             %Identifier{name: :fn} = head,
             %Tuple{elements: params, meta: tmeta} = tup | body
           ]
         } = node,
         env,
         %{args: argument_types, result: result_type} = signature,
         meta
       ) do
    if tmeta[:variadic] || length(params) != length(argument_types) do
      error("quantidade de parâmetros não corresponde à spec", meta)
    else
      with {:ok, fn_env} <- Binding.bind_fn_params(tup, Env.new(env), argument_types),
           fn_env =
             Enum.reduce(
               Map.get(signature, :bounds, %{}),
               %{fn_env | allow_forward_functions: true},
               fn {name, bound}, acc ->
                 Env.put_type_bound(acc, name, bound)
               end
             ),
           {:ok, rewritten_body} <-
             Infer.with_rigid_bounds(Map.get(signature, :bounds, %{}), fn ->
               with {:ok, checked_body, checked_env} <-
                      check_declared_body(body, fn_env, result_type),
                    {:ok, narrowed_body} <-
                      check_result_type(checked_body, checked_env, result_type, meta) do
                 {:ok, narrowed_body}
               end
             end) do
        {:ok,
         %List{
           node
           | elements: [head, tup | rewritten_body],
             meta: Map.put(node.meta, :inferred_signature, signature)
         }, env}
      end
    end
  end

  defp check_overload_definition(value, env, members, meta) do
    result =
      Enum.reduce_while(members, {:ok, []}, fn member, {:ok, acc} ->
        signature =
          case member do
            {:Fn, args, result} -> %{args: args, result: result}
            %{args: _, result: _} -> member
          end

        case check_declared_value(value, env, signature, meta) do
          {:ok, rewritten, _} -> {:cont, {:ok, [rewritten | acc]}}
          error -> {:halt, error}
        end
      end)

    case result do
      {:ok, variants} ->
        [first | _] = ordered = Enum.reverse(variants)

        checked =
          case first do
            %List{elements: [%Identifier{name: :fn} | _]} ->
              %{first | meta: Map.put(first.meta, :overload_variants, ordered)}

            _ ->
              first
          end

        {:ok, checked, env}

      error ->
        error
    end
  end

  defp check_declared_expression(value, env, expected, meta) do
    with {:ok, rewritten, _} <- TypeChecker.check(value, env, :expression) do
      actual = rewritten |> Binding.binding_for(env) |> Map.fetch!(:type)

      if Gradual.constrain(actual, expected) == :ok or
           TypeParser.bounded_subtype?(actual, expected, env),
         do: {:ok, Gradual.narrow(rewritten, actual, expected), env},
         else:
           error(
             "valor declarado tem tipo #{Type.format(actual)}, esperado #{Type.format(expected)}",
             meta
           )
    end
  end

  defp check_declared_body([], env, _expected), do: {:ok, [], env}

  defp check_declared_body(body, env, expected) do
    {prefix, [last]} = Enum.split(body, -1)

    scope =
      if match?({:Fn, _, _}, expected) or match?({:List, _}, expected),
        do: {:expected, expected},
        else: :local

    with {:ok, checked_prefix, next_env} <- TypeChecker.check_sequence(prefix, env, :local),
         {:ok, checked_last, final_env} <- TypeChecker.check(last, next_env, scope) do
      {:ok, checked_prefix ++ [checked_last], final_env}
    end
  end

  defp check_result_type(body, env, expected, meta) do
    actual = body |> Elixir.List.last() |> Binding.binding_for(env) |> Map.fetch!(:type)

    if Gradual.constrain(actual, expected) == :ok or
         TypeParser.bounded_subtype?(actual, expected, env),
       do: {:ok, narrow_body_result(body, actual, expected)},
       else:
         error(
           "retorno da função tem tipo #{Type.format(actual)}, esperado #{Type.format(expected)}",
           meta
         )
  end

  defp narrow_body_result([], _, _), do: []

  defp narrow_body_result(body, actual, expected) do
    Elixir.List.update_at(body, -1, &Gradual.narrow(&1, actual, expected))
  end
end
