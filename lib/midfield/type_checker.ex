defmodule Midfield.TypeChecker do
  @moduledoc "Valida identificadores, aridades e assinaturas de funções na AST expandida."

  alias Core.AST
  alias Core.AST.{Identifier, List, Tuple}
  alias Core.Env
  alias Core.Infer
  alias Core.Type
  alias Midfield.{Binding, CallChecker, DeclarationChecker, DefinitionReadiness, TypeParser}

  @compiler_keywords [:"def-macro", :"def-module", :unquote, :"unquote-splicing", :quote]
  @special_forms [
    :"<:",
    :def,
    :fn,
    :let,
    :if,
    :_type,
    :spec,
    :"def-type",
    :_ffi,
    :_unsafe_ffi,
    :"Type/prev"
  ]
  @primitive_types Type.primitive_types()
  @type_operators [:U, :&]
  @reserved_names @compiler_keywords ++ @special_forms ++ @primitive_types ++ @type_operators

  def reserved_names, do: @reserved_names

  defdelegate collect_forward_signatures(forms, env), to: DeclarationChecker
  defdelegate prepare_declaration(form, env), to: DeclarationChecker

  def run(%AST.Module{} = module, env) do
    forward_env = collect_forward_signatures(module.body, env)

    with {:ok, checked_forms, checked_env} <- check_module_forms(module.body, forward_env) do
      {:ok, %AST.Module{module | body: Enum.map(checked_forms, &runtime_signature/1)},
       %{checked_env | forward_signatures: env.forward_signatures}}
    else
      {:error, message} -> {:error, with_file(message, env)}
    end
  end

  def run(ast, env) do
    with {:ok, rewritten, checked_env} <- check_module_form(ast, env) do
      {:ok, runtime_signature(rewritten), checked_env}
    else
      {:error, message} -> {:error, with_file(message, env)}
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

  @doc false
  def check_macro_body(forms, parameters, env) do
    bindings = Enum.map(parameters, fn _ -> Binding.unknown_binding() end)

    with {:ok, fn_env} <- Binding.bind_param_types(parameters, bindings, Env.new(env)),
         {:ok, checked, _} <- check_sequence(forms, fn_env, :local) do
      {:ok, Enum.map(checked, &runtime_signature/1)}
    end
  end

  defp with_file(message, %{file: nil}), do: message
  defp with_file(message, %{file: file}), do: "#{file}: #{message}"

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

  def check(
        %List{elements: [%Identifier{name: :"def-type"}, %Identifier{} = name, type]},
        env,
        :module
      ) do
    with :ok <- TypeParser.check_type_name(name, env) do
      prev_type = Env.get_type(env, name.name)
      key = {name.name, System.unique_integer([:positive, :monotonic])}
      type_env = Env.put_type(env, name.name, {:self_type, name.name, key, []})

      type_env =
        if prev_type,
          do: %{
            type_env
            | prev_bindings: Map.put(type_env.prev_bindings, {:type, name.name}, prev_type)
          },
          else: type_env

      with {:ok, parsed_type} <- TypeParser.parse_type_definition(type, type_env) do
        {:ok, nil, Env.put_type(env, name.name, parsed_type)}
      end
    end
  end

  def check(
        %List{elements: [%Identifier{name: :def} = head, %Identifier{} = name, value]} = node,
        env,
        :module
      ) do
    cond do
      name.name == :Any ->
        TypeParser.removed_any(name.meta)

      name.name in @reserved_names ->
        error("identificador reservado #{name.name}", name.meta)

      Env.has_type?(env, name.name) ->
        error("nome de variável coincide com tipo: #{name.name}", name.meta)

      true ->
        signature = Env.get_module_type(env, {:spec, name.name})
        prev_binding = Env.get_var(env, name.name)

        binding =
          Binding.binding_for(value, env)
          |> Binding.binding_with_signature(signature)
          |> Binding.annotate_ffi_binding(value)

        recursive_type =
          if is_nil(signature) and match?(%List{elements: [%Identifier{name: :fn} | _]}, value),
            do: Infer.fresh(),
            else: nil

        value_env =
          cond do
            recursive_type ->
              Env.new(env) |> Env.put_def(name.name, %{type: recursive_type, arity: :unknown})

            not is_nil(signature) ->
              Env.new(env) |> Env.put_def(name.name, binding)

            true ->
              %{Env.new(env) | defining: name.name}
          end

        value_env =
          if prev_binding,
            do: %{
              value_env
              | prev_bindings: Map.put(value_env.prev_bindings, {:var, name.name}, prev_binding)
            },
            else: value_env

        with {:ok, rewritten_value, _} <-
               DeclarationChecker.check_definition_value(
                 value,
                 value_env,
                 signature,
                 name.name,
                 name.meta
               ),
             :ok <-
               Binding.constrain_definition(recursive_type, rewritten_value, value_env, name.meta) do
          final_binding =
            if is_nil(signature) do
              inferred = Binding.binding_for(rewritten_value, env)
              scheme = Infer.generalize(inferred.type)

              display_type =
                if match?({:Fn, _, _}, inferred.type),
                  do: inferred.type,
                  else: Infer.coalesce(inferred.type)

              inferred |> Map.put(:type, display_type) |> Map.put(:scheme, scheme)
            else
              binding
            end

          final_binding =
            final_binding
            |> Map.put(:definition_key, {env.current_module, name.name})
            |> Map.put(
              :definition_dependencies,
              DefinitionReadiness.dependencies(rewritten_value)
            )

          checked_meta =
            case Binding.function_signature(final_binding) do
              %{args: _, result: _} = function_type ->
                Map.put(node.meta, :function_signature, function_type)

              _ ->
                node.meta
            end

          checked_meta = Map.put(checked_meta, :declared_signature, signature)

          next_env =
            env
            |> Env.delete_type({:spec, name.name})
            |> Env.put_def(name.name, final_binding)

          {:ok, %List{node | elements: [head, name, rewritten_value], meta: checked_meta},
           next_env}
        end
    end
  end

  def check(%List{elements: [%Identifier{name: :def} | _]} = node, _env, _scope),
    do: error("declaração def fora do módulo ou inválida", node.meta)

  def check(
        %List{elements: [%Identifier{name: :fn} = head, %Tuple{} = params_tuple | body]} = node,
        env,
        _scope
      ) do
    parameter_types =
      Enum.with_index(params_tuple.elements)
      |> Enum.map(fn {_, index} ->
        variable = Infer.fresh()
        if params_tuple.meta[:variadic] == index, do: {:List, variable}, else: variable
      end)

    bindings = Enum.map(parameter_types, &%{type: &1, arity: :unknown})

    with {:ok, fn_env} <- Binding.bind_param_types(params_tuple.elements, bindings, Env.new(env)),
         {:ok, rewritten_body, _} <- check_sequence(body, fn_env, :local),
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

  def check(
        %List{elements: [%Identifier{name: :let} = head, %Tuple{elements: []} = tup | body]} =
          node,
        env,
        _scope
      ) do
    with {:ok, rewritten_body, _} <- check_sequence(body, Env.new(env), :local) do
      {:ok, %List{node | elements: [head, tup | rewritten_body]}, env}
    end
  end

  def check(
        %List{
          elements: [
            %Identifier{name: :let} = head,
            %Tuple{elements: bindings} = tup | body
          ],
          meta: meta
        } = node,
        env,
        _scope
      ) do
    if rem(length(bindings), 2) != 0 do
      error("let deve conter pares de identificador e valor", meta)
    else
      pairs = Enum.chunk_every(bindings, 2)
      bound_names = Enum.map(pairs, &hd/1)

      case find_duplicate_bindings(bound_names) do
        {:duplicate, dup_node} ->
          error("declaração duplicada de #{dup_node.name}", dup_node.meta || meta)

        :ok ->
          with {:ok, rewritten_pairs, let_env} <- check_let_bindings(pairs, env, Env.new(env), []),
               :ok <- constrain_exhaustive_subject(let_env, meta),
               {:ok, rewritten_body, _} <- check_sequence(body, let_env, :local) do
            flat_bindings = Enum.flat_map(rewritten_pairs, fn {k, v} -> [k, v] end)

            {:ok,
             %List{
               node
               | elements: [head, %Tuple{tup | elements: flat_bindings} | rewritten_body]
             }, env}
          end
      end
    end
  end

  def check(
        %List{elements: [%Identifier{name: :if} = head, cond_expr, then_expr, else_expr]} = node,
        env,
        _scope
      ) do
    with {:ok, c, _} <- check(cond_expr, env, :expression),
         {then_env, else_env} = branch_envs(c, env),
         {:ok, t, _} <- check(then_expr, then_env, :expression),
         {:ok, e, _} <- check(else_expr, else_env, :expression) do
      result =
        Binding.list_element_type([
          Binding.binding_for(t, then_env).type,
          Binding.binding_for(e, else_env).type
        ])

      {:ok,
       %List{node | elements: [head, c, t, e], meta: Map.put(node.meta, :result_type, result)},
       env}
    end
  end

  def check(%List{elements: [%Identifier{name: :if} | _], meta: meta}, _env, _scope),
    do: error("if espera exatamente 3 argumentos", meta)

  def check(%List{elements: [%Identifier{name: :_type}, type], meta: meta}, env, _scope) do
    with {:ok, parsed} <- TypeParser.parse_type(type, env) do
      {:ok, %AST.Literal{type: :Type, value: parsed, meta: meta}, env}
    end
  end

  def check(%List{elements: [%Identifier{name: name} | _]} = node, env, _scope)
      when name in [:_ffi, :_unsafe_ffi] do
    case Binding.ffi_target(node) do
      {:ok, _module, _function, _arity} -> {:ok, node, env}
      :error -> Binding.invalid_ffi(Binding.public_ffi_name(name), node.meta)
    end
  end

  def check(
        %List{elements: [%Identifier{name: :"<:"}, type1, type2], meta: meta},
        env,
        scope
      ) do
    res1 = resolve_type_operand(type1, env, scope)
    res2 = resolve_type_operand(type2, env, scope)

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

  def check(%List{elements: [%Identifier{name: :"<:"} | _], meta: meta}, _env, _scope) do
    error("<: espera exatamente 2 argumentos", meta)
  end

  def check(
        %List{elements: [%Identifier{name: :"Type/prev"}, %Identifier{name: name}], meta: meta} =
          node,
        env,
        _scope
      ) do
    case Map.fetch(env.prev_bindings, {:var, name}) do
      {:ok, binding} ->
        instantiated = Binding.instantiate_binding(binding)
        {:ok, %{node | meta: Map.put(meta, :checked_binding, instantiated)}, env}

      :error ->
        error("sem definição anterior para #{name}", meta)
    end
  end

  def check(%List{elements: [%Identifier{name: :"Type/prev"} | _], meta: meta}, _env, _scope) do
    error("Type/prev espera um identificador", meta)
  end

  def check(%List{elements: [%Identifier{name: name} | _]} = node, _env, _scope)
      when name in @special_forms,
      do: error("forma especial inválida: #{name}", node.meta)

  def check(%List{elements: [head | args], meta: meta} = node, env, scope) do
    type = Binding.binding_for(head, env).type

    case type do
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

  def check(%List{elements: []} = node, env, _scope), do: {:ok, node, env}

  def check(%Tuple{elements: elements} = node, env, _scope) do
    with {:ok, rewritten, _} <- check_sequence(elements, env, :expression) do
      {:ok, %Tuple{node | elements: rewritten}, env}
    end
  end

  def check(%AST.Map{pairs: pairs} = node, env, _scope) do
    Enum.reduce_while(pairs, {:ok, []}, fn {key, value}, {:ok, acc} ->
      with {:ok, rk, _} <- check(key, env, :expression),
           {:ok, rv, _} <- check(value, env, :expression) do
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

  def check(%Identifier{name: name, meta: meta} = node, env, _scope) do
    forward = Binding.forward_binding(env, name)

    cond do
      name == :Any ->
        TypeParser.removed_any(meta)

      name in @special_forms ->
        error("identificador não declarado: #{name}", meta)

      forward ->
        binding = Binding.instantiate_binding(forward)

        new_meta =
          meta
          |> Map.put(:checked_binding, binding)
          |> Map.put(:forward_definition, {env.current_module, name})

        {:ok, %{node | meta: new_meta}, env}

      env.defining == name and is_nil(Env.lookup(env, :vars, name)) ->
        error("identificador não declarado: #{name}", meta)

      Binding.pending_local_spec?(env, name) ->
        error("identificador usado antes da definição: #{name}", meta)

      not Env.has_var?(env, name) ->
        error("identificador não declarado: #{name}", meta)

      true ->
        binding = Env.get_var(env, name)
        instantiated = Binding.instantiate_binding(binding)
        {:ok, %{node | meta: Map.put(meta, :checked_binding, instantiated)}, env}
    end
  end

  def check(%AST.Literal{} = node, env, _scope), do: {:ok, node, env}

  defp branch_envs(%List{meta: %{narrows: {name, pattern}}}, env) do
    binding = Binding.binding_for(%Identifier{name: name}, env)
    domain = Infer.coalesce(binding.type, :negative)
    then_type = Type.refine(domain, pattern)
    remaining = Type.subtract(domain, pattern)
    else_type = if remaining == domain, do: binding.type, else: remaining

    {Env.new(env)
     |> Env.put_var(name, %{type: then_type, arity: Binding.arity_for_type(then_type)}),
     Env.new(env)
     |> Env.put_var(name, %{type: else_type, arity: Binding.arity_for_type(else_type)})}
  end

  defp branch_envs(_, env), do: {Env.new(env), Env.new(env)}

  defp constrain_exhaustive_subject(env, %{exhaustive_patterns: {name, patterns}} = meta) do
    case Env.get_var(env, name) do
      %{type: {:infer, _} = variable} when patterns != [] ->
        with {:ok, types} <- TypeParser.parse_types(patterns, env),
             {:ok, tests} <- CallChecker.testable_patterns(types, meta) do
          upper = Type.union(tests)

          case Infer.constrain(variable, upper) do
            :ok ->
              :ok

            {:error, {actual, expected}} ->
              error(
                "type-case: tipo #{Type.format(actual)} incompatível com #{Type.format(expected)}",
                meta
              )
          end
        end

      _ ->
        :ok
    end
  end

  defp constrain_exhaustive_subject(_, _), do: :ok

  defp resolve_type_operand(node, env, _scope) do
    case TypeParser.parse_type(node, env) do
      {:ok, parsed} ->
        {:static, parsed}

      {:error, reason} ->
        case node do
          %Identifier{name: name} ->
            if Env.has_var?(env, name) do
              case check(node, env, :expression) do
                {:ok, rewritten, new_env} -> {:dynamic, rewritten, new_env}
                {:error, _} = error -> error
              end
            else
              {:error, reason}
            end

          %List{elements: [%Identifier{name: name} | _]}
          when name in @type_operators or name in @primitive_types ->
            {:error, reason}

          %List{elements: [%Identifier{name: name} | _]} ->
            if Env.has_type?(env, name) do
              {:error, reason}
            else
              case check(node, env, :expression) do
                {:ok, rewritten, new_env} -> {:dynamic, rewritten, new_env}
                {:error, _} = error -> error
              end
            end

          _ ->
            case check(node, env, :expression) do
              {:ok, rewritten, new_env} -> {:dynamic, rewritten, new_env}
              {:error, _} = error -> error
            end
        end
    end
  end

  defp to_runtime_operand({:static, parsed}, meta, env) do
    {%AST.Literal{type: :Type, value: parsed, meta: meta}, env}
  end

  defp to_runtime_operand({:dynamic, rewritten, new_env}, _meta, _env) do
    {rewritten, new_env}
  end

  defp check_let_bindings([], _eval_env, let_env, acc), do: {:ok, Enum.reverse(acc), let_env}

  defp check_let_bindings([[name_node, val_node] | rest], eval_env, let_env, acc) do
    case name_node do
      %Identifier{} = name ->
        with {:ok, rewritten_val, _} <- check(val_node, let_env, :expression),
             {:ok, next_let_env} <-
               Binding.bind_name(name, let_env, Binding.binding_for(rewritten_val, let_env)) do
          check_let_bindings(rest, eval_env, next_let_env, [{name, rewritten_val} | acc])
        end

      _ ->
        error("let deve conter pares de identificador e valor", Map.get(name_node, :meta, %{}))
    end
  end

  defp find_duplicate_bindings(identifiers) do
    names =
      Enum.map(identifiers, fn
        %Identifier{name: n} -> n
        _ -> nil
      end)

    valid_names = Enum.reject(names, &is_nil/1)

    case valid_names -- Enum.uniq(valid_names) do
      [] -> :ok
      [dup | _] -> {:duplicate, Enum.find(identifiers, &(&1.name == dup))}
    end
  end

  def check_sequence(forms, env, scope) do
    Enum.reduce_while(forms, {:ok, [], env}, fn form, {:ok, acc, current_env} ->
      case check(form, current_env, scope) do
        {:ok, rewritten, next_env} ->
          {:cont, {:ok, [rewritten | acc], continuation_env(rewritten, next_env)}}

        {:error, _} = error ->
          {:halt, error}
      end
    end)
    |> case do
      {:ok, reversed, final_env} -> {:ok, Enum.reverse(reversed), final_env}
      error -> error
    end
  end

  defp continuation_env(
         %List{elements: [%Identifier{name: :if}, condition, yes, no]},
         env
       ) do
    {yes_env, no_env} = branch_envs(condition, env)

    case condition do
      %List{meta: %{narrows: {name, _}}} ->
        cond do
          Binding.binding_for(no, no_env).type == :Never ->
            Env.put_var(env, name, Env.get_var(yes_env, name))

          Binding.binding_for(yes, yes_env).type == :Never ->
            Env.put_var(env, name, Env.get_var(no_env, name))

          true ->
            env
        end

      _ ->
        env
    end
  end

  defp continuation_env(_, env), do: env

  def error(message, meta) when is_map(meta),
    do:
      {:error,
       "#{message} na linha #{Map.get(meta, :line, "?")}" <>
         if(meta[:macro], do: " (na expansão de #{meta[:macro]})", else: "")}

  def error(message, _meta), do: {:error, message}
end
