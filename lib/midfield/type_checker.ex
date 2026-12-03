defmodule Midfield.TypeChecker do
  @moduledoc "Valida identificadores, aridades e assinaturas de funções na AST expandida."

  alias Core.AST
  alias Core.AST.{Identifier, List, Tuple}
  alias Core.Env
  alias Core.Infer
  alias Core.Type
  alias Midfield.{DefinitionReadiness, Gradual}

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
    :_unsafe_ffi
  ]
  @foreign_guard :"Prelude/guard-boundary"
  @prelude_file Path.expand("../stdlib/prelude.exl", __DIR__)
  @primitive_types Type.primitive_types()
  @type_operators [:U, :&]
  @reserved_names @compiler_keywords ++ @special_forms ++ @primitive_types ++ @type_operators
  @arithmetic [:+, :-, :*, :/, :**]
  @unknown_binding %{type: :Unknown, arity: :unknown}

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
  def collect_forward_signatures(forms, env) do
    names =
      for %List{
            elements: [
              %Identifier{name: :def},
              %Identifier{name: name},
              %List{elements: [%Identifier{name: :fn} | _]}
            ]
          } <- forms,
          do: name

    declarations =
      Enum.reduce(forms, env, fn
        %List{elements: [%Identifier{name: name} | _]} = form, current
        when name in [:spec, :"def-type"] ->
          case prepare_declaration(form, current) do
            {:ok, _, next} -> next
            _ -> current
          end

        _, current ->
          current
      end)

    signatures =
      for name <- names,
          signature = Env.get_module_type(declarations, {:spec, name}),
          signature != nil,
          Enum.all?(spec_members(signature), &is_integer(spec_arity(&1))),
          into: %{},
          do: {name, signature}

    %{env | forward_signatures: signatures}
  end

  @doc false
  def prepare_declaration(%List{elements: [%Identifier{name: :spec} | _]} = form, env) do
    with {:ok, name, type} <- read_spec(form, env) do
      {:ok, nil, Env.put_type(env, {:spec, name}, type)}
    end
  end

  def prepare_declaration(%List{elements: [%Identifier{name: name} | _]} = form, env)
      when name in [:"def-type", :def],
      do: run(form, env)

  def prepare_declaration(_form, env), do: {:ok, nil, env}

  @doc false
  def check_macro_body(forms, parameters, env) do
    bindings = Enum.map(parameters, fn _ -> @unknown_binding end)

    with {:ok, fn_env} <- bind_param_types(parameters, bindings, Env.new(env)),
         {:ok, checked, _} <- check_sequence(forms, fn_env, :local) do
      {:ok, Enum.map(checked, &runtime_signature/1)}
    end
  end

  defp with_file(message, %{file: nil}), do: message
  defp with_file(message, %{file: file}), do: "#{file}: #{message}"

  defp check_module_forms([], env), do: {:ok, [], env}

  defp check_module_forms([%List{elements: [%Identifier{name: :spec} | _]} = spec | rest], env) do
    with {:ok, name, declared_type} <- read_spec(spec, env),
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

  defp check(
         %List{elements: [%Identifier{name: :"def-type"}, %Identifier{} = name, type]},
         env,
         :module
       ) do
    with :ok <- check_type_name(name, env),
         {:ok, parsed_type} <- parse_type_definition(type, env) do
      {:ok, nil, Env.put_type(env, name.name, parsed_type)}
    end
  end

  defp check(
         %List{elements: [%Identifier{name: :def} = head, %Identifier{} = name, value]} = node,
         env,
         :module
       ) do
    cond do
      name.name == :Any ->
        removed_any(name.meta)

      name.name in @reserved_names ->
        error("identificador reservado #{name.name}", name.meta)

      Map.has_key?(env.defs, {env.current_module, name.name}) ->
        error("declaração duplicada de #{name.name}", name.meta)

      Env.has_type?(env, name.name) ->
        error("nome de variável coincide com tipo: #{name.name}", name.meta)

      true ->
        signature = Env.get_module_type(env, {:spec, name.name})

        binding =
          binding_for(value, env)
          |> binding_with_signature(signature)
          |> annotate_ffi_binding(value)

        recursive_type =
          if is_nil(signature) and match?(%List{elements: [%Identifier{name: :fn} | _]}, value),
            do: Infer.fresh(),
            else: nil

        value_env =
          if recursive_type do
            Env.new(env) |> Env.put_def(name.name, %{type: recursive_type, arity: :unknown})
          else
            if is_nil(signature), do: env, else: Env.new(env) |> Env.put_def(name.name, binding)
          end

        with {:ok, rewritten_value, _} <-
               check_definition_value(value, value_env, signature, name.name, name.meta),
             :ok <- constrain_definition(recursive_type, rewritten_value, value_env, name.meta) do
          final_binding =
            if is_nil(signature) do
              inferred = binding_for(rewritten_value, env)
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
            case function_signature(final_binding) do
              %{args: _, result: _} = function_type ->
                Map.put(node.meta, :function_signature, function_type)

              _ ->
                node.meta
            end

          checked_meta = Map.put(checked_meta, :declared_signature, signature)

          {:ok, %List{node | elements: [head, name, rewritten_value], meta: checked_meta},
           Env.put_def(env, name.name, final_binding)}
        end
    end
  end

  defp check(%List{elements: [%Identifier{name: :def} | _]} = node, _env, _scope),
    do: error("declaração def fora do módulo ou inválida", node.meta)

  defp check(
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

    with {:ok, fn_env} <- bind_param_types(params_tuple.elements, bindings, Env.new(env)),
         fn_env = %{fn_env | infer_types: true, infer_parameters: nil},
         {:ok, rewritten_body, _} <- check_sequence(body, fn_env, :local),
         {:ok, signature} <- infer_fn_signature(params_tuple.elements, rewritten_body, fn_env) do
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

  defp check(
         %List{elements: [%Identifier{name: :let} = head, %Tuple{elements: []} = tup | body]} =
           node,
         env,
         _scope
       ) do
    with {:ok, rewritten_body, _} <- check_sequence(body, Env.new(env), :local) do
      {:ok, %List{node | elements: [head, tup | rewritten_body]}, env}
    end
  end

  defp check(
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

  defp check(
         %List{elements: [%Identifier{name: :if} = head, cond_expr, then_expr, else_expr]} = node,
         env,
         _scope
       ) do
    with {:ok, c, _} <- check(cond_expr, env, :expression),
         {then_env, else_env} = branch_envs(c, env),
         {:ok, t, _} <- check(then_expr, then_env, :expression),
         {:ok, e, _} <- check(else_expr, else_env, :expression) do
      result = list_element_type([binding_for(t, then_env).type, binding_for(e, else_env).type])

      {:ok,
       %List{node | elements: [head, c, t, e], meta: Map.put(node.meta, :result_type, result)},
       env}
    end
  end

  defp check(%List{elements: [%Identifier{name: :if} | _], meta: meta}, _env, _scope),
    do: error("if espera exatamente 3 argumentos", meta)

  defp check(%List{elements: [%Identifier{name: :_type}, type], meta: meta}, env, _scope) do
    with {:ok, parsed} <- parse_type(type, env) do
      {:ok, %AST.Literal{type: :Type, value: parsed, meta: meta}, env}
    end
  end

  defp check(%List{elements: [%Identifier{name: name} | _]} = node, env, _scope)
       when name == :_unsafe_ffi do
    case ffi_target(node) do
      {:ok, _module, _function, _arity} -> {:ok, node, env}
      :error -> invalid_ffi(public_ffi_name(name), node.meta)
    end
  end

  defp check(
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

  defp check(%List{elements: [%Identifier{name: :"<:"} | _], meta: meta}, _env, _scope) do
    error("<: espera exatamente 2 argumentos", meta)
  end

  defp check(%List{elements: [%Identifier{name: name} | _]} = node, _env, _scope)
       when name in @special_forms,
       do: error("forma especial inválida: #{name}", node.meta)

  defp check(%List{elements: [head | args], meta: meta} = node, env, scope) do
    type = binding_for(head, env).type

    case type do
      {:Union, members} ->
        check_composite_call(node, head, args, members, :union, env, meta)

      {:Intersection, members} ->
        check_composite_call(node, head, args, members, :intersection, env, meta)

      {:infer, _} ->
        check_solver_call(node, head, args, env, meta)

      _ ->
        check_simple_call(node, head, args, env, scope, meta)
    end
  end

  defp check(%List{elements: []} = node, env, _scope), do: {:ok, node, env}

  defp check(%Tuple{elements: elements} = node, env, _scope) do
    with {:ok, rewritten, _} <- check_sequence(elements, env, :expression) do
      {:ok, %Tuple{node | elements: rewritten}, env}
    end
  end

  defp check(%AST.Map{pairs: pairs} = node, env, _scope) do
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

  defp check(%Identifier{name: name, meta: meta} = node, env, _scope) do
    forward = forward_binding(env, name)

    cond do
      name == :Any ->
        removed_any(meta)

      name in @special_forms ->
        error("identificador não declarado: #{name}", meta)

      forward ->
        binding = instantiate_binding(forward)

        new_meta =
          meta
          |> Map.put(:checked_binding, binding)
          |> Map.put(:forward_definition, {env.current_module, name})

        {:ok, %{node | meta: new_meta}, env}

      pending_local_spec?(env, name) ->
        error("identificador usado antes da definição: #{name}", meta)

      not Env.has_var?(env, name) ->
        error("identificador não declarado: #{name}", meta)

      true ->
        binding = Env.get_var(env, name)
        instantiated = instantiate_binding(binding)
        {:ok, %{node | meta: Map.put(meta, :checked_binding, instantiated)}, env}
    end
  end

  defp check(%AST.Literal{} = node, env, _scope), do: {:ok, node, env}

  defp testable_type(type, meta) do
    case Type.testable(type) do
      {:ok, pattern} -> {:ok, pattern}
      :error -> error("tipo não testável: #{Type.format(type)}", meta)
    end
  end

  defp branch_envs(%List{meta: %{narrows: {name, pattern}}}, env) do
    binding = binding_for(%Identifier{name: name}, env)
    domain = Infer.coalesce(binding.type, :negative)
    then_type = Type.refine(domain, pattern)
    remaining = Type.subtract(domain, pattern)
    else_type = if remaining == domain, do: binding.type, else: remaining

    {Env.new(env) |> Env.put_var(name, %{type: then_type, arity: arity_for_type(then_type)}),
     Env.new(env) |> Env.put_var(name, %{type: else_type, arity: arity_for_type(else_type)})}
  end

  defp branch_envs(_, env), do: {Env.new(env), Env.new(env)}

  defp constrain_exhaustive_subject(env, %{exhaustive_patterns: {name, patterns}} = meta) do
    case Env.get_var(env, name) do
      %{type: {:infer, _} = variable} when patterns != [] ->
        with {:ok, types} <- parse_types(patterns, env),
             {:ok, tests} <- testable_patterns(types, meta) do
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

  defp testable_patterns(types, meta) do
    Enum.reduce_while(types, {:ok, []}, fn type, {:ok, acc} ->
      case testable_type(type, meta) do
        {:ok, test} -> {:cont, {:ok, [test | acc]}}
        error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, tests} -> {:ok, Enum.reverse(tests)}
      error -> error
    end
  end

  defp forward_binding(%{allow_forward_functions: true} = env, name) do
    signature = Map.get(env.forward_signatures, name)

    if not is_nil(signature) and is_nil(Env.lookup(env, :vars, name)) and
         is_nil(Env.lookup(env, :defs, {env.current_module, name})) do
      binding_with_signature(@unknown_binding, signature)
    end
  end

  defp forward_binding(_, _), do: nil

  defp pending_local_spec?(env, name) do
    not is_nil(Env.get_module_type(env, {:spec, name})) and
      is_nil(Env.lookup(env, :defs, {env.current_module, name}))
  end

  defp check_simple_call(%List{} = node, head, args, env, _scope, meta) do
    with {:ok, [checked_head | checked_args], _} <- check_call_arguments(head, args, env),
         :ok <- check_callability(checked_head, env, meta),
         :ok <- check_arity(checked_head, length(args), env, meta) do
      binding = call_binding(checked_head, env)

      case function_signature(binding) do
        %{args: expected, result: result} = signature ->
          pairs = solver_pairs(checked_args, expected, signature, env, binding)

          case constrain_arguments(pairs, meta) do
            :ok ->
              if Infer.unresolved_negative?(
                   result,
                   Map.get(signature, :generic_variables, []),
                   :positive
                 ) do
                error("variável de tipo sem solução no retorno de #{call_name(head)}", meta)
              else
                result = if gradual_arithmetic?(head, pairs, env), do: :Dynamic, else: result
                args = narrow_call_arguments(checked_args, expected, signature, env, binding)

                with {:ok, narrowed_node, args} <- apply_type_predicate(node, args, signature) do
                  checked_call(narrowed_node, checked_head, args, result, env)
                end
              end

            {:error, {actual, required, detail}} ->
              error(argument_error(head, actual, required, detail), meta)
          end

        _ ->
          case Infer.coalesce(binding.type) do
            :Dynamic ->
              check_dynamic_call(node, checked_head, checked_args, env)

            _ when is_tuple(binding.type) and elem(binding.type, 0) == :infer ->
              variable = binding.type
              types = Enum.map(checked_args, &binding_for(&1, env).type)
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
                  error("tipos incompatíveis #{Type.format(a)} e #{Type.format(b)}", meta)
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
    end
  end

  defp apply_type_predicate(node, args, %{predicate: {value_index, type_index}}) do
    case Enum.at(args, type_index) do
      %AST.Literal{type: :Type, value: type} = literal ->
        with {:ok, pattern} <- testable_type(type, node.meta) do
          node =
            case Enum.at(args, value_index) do
              %Identifier{name: name} ->
                %{node | meta: Map.put(node.meta, :narrows, {name, pattern})}

              _ ->
                node
            end

          {:ok, node, Elixir.List.replace_at(args, type_index, %{literal | value: pattern})}
        end

      _ ->
        error("predicado de tipo espera um descritor de tipo", node.meta)
    end
  end

  defp apply_type_predicate(node, args, _signature), do: {:ok, node, args}

  defp checked_call(node, head, args, result, env) do
    {:ok, %{node | elements: [head | args], meta: Map.put(node.meta, :result_type, result)}, env}
  end

  defp check_dynamic_call(node, head, args, env) do
    target = {:Fn, Elixir.List.duplicate(:Dynamic, length(args)), :Dynamic}
    checked_call(node, Gradual.narrow_explicitly(head, :Dynamic, target), args, :Dynamic, env)
  end

  defp gradual_arithmetic?(%Identifier{name: name}, pairs, env) when name in @arithmetic do
    Env.get_var(env, name) == Env.lookup(env, :defs, {:Prelude, name}) and
      Enum.any?(pairs, fn {actual, _} -> Gradual.dynamic_value?(Infer.coalesce(actual)) end)
  end

  defp gradual_arithmetic?(_head, _pairs, _env), do: false

  defp narrow_call_arguments(nodes, expected, signature, env, binding) do
    targets =
      case Map.get(signature, :variadic_fixed) do
        nil ->
          expected

        count ->
          {:List, element} = Enum.at(expected, count)
          Enum.take(expected, count) ++ Elixir.List.duplicate(element, length(nodes) - count)
      end

    Enum.zip_with(nodes, targets, fn arg, target ->
      actual =
        unwrap_ffi_argument(binding_for(arg, env).type, Map.get(binding, :ffi_unwrap, false))

      Gradual.narrow(arg, actual, target)
    end)
  end

  defp constrain_arguments([{actual, :Never}], %{exhaustiveness_check: true}) do
    if Infer.coalesce(actual, :negative) == :Never,
      do: :ok,
      else: {:error, {actual, :Never, {actual, :Never}}}
  end

  defp constrain_arguments(pairs, meta) do
    pairs
    |> Enum.sort_by(fn {actual, _} -> Gradual.gradual?(actual) end)
    |> Enum.reduce_while(:ok, fn {actual, required}, :ok ->
      if match?({:Fn, _, _}, required), do: Infer.note_use(actual, Map.get(meta, :line, "?"))

      case Gradual.constrain(actual, required) do
        :ok -> {:cont, :ok}
        {:error, detail} -> {:halt, {:error, {actual, required, detail}}}
      end
    end)
  end

  defp argument_error(%Identifier{name: name}, actual, :Never, _detail)
       when name in [:absurd, :"Prelude/absurd"],
       do:
         "argumento de absurd: esperado Never; tipos restantes: #{Type.format(Infer.describe(actual))}"

  defp argument_error(head, actual, required, {sub, super}) do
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

  defp solver_pairs(args, expected, signature, env, binding) do
    types =
      Enum.map(
        args,
        &unwrap_ffi_argument(binding_for(&1, env).type, Map.get(binding, :ffi_unwrap, false))
      )

    case Map.get(signature, :variadic_fixed) do
      nil ->
        Enum.zip(types, expected)

      count ->
        {fixed, rest} = Enum.split(types, count)

        Enum.zip(fixed, Enum.take(expected, count)) ++
          [
            {{:List, if(rest == [], do: :Never, else: list_element_type(rest))},
             Enum.at(expected, count)}
          ]
    end
  end

  defp check_solver_call(%List{} = node, head, args, env, meta) do
    with {:ok, [checked_head | checked_args], _} <- check_call_arguments(head, args, env) do
      actual = binding_for(checked_head, env).type

      if Infer.coalesce(actual) == :Dynamic do
        check_dynamic_call(node, checked_head, checked_args, env)
      else
        types = Enum.map(checked_args, &binding_for(&1, env).type)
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

  defp instantiate_binding(%{scheme: scheme} = binding) do
    type = Infer.instantiate(scheme)
    binding = binding |> Map.delete(:scheme) |> Map.put(:type, type)

    case {type, Map.get(binding, :signature)} do
      {{:Fn, args, result}, %{args: _, result: _} = sig} ->
        Map.put(binding, :signature, %{sig | args: args, result: result})

      _ ->
        Map.delete(binding, :signature)
    end
  end

  defp instantiate_binding(%{signature: %{type_vars: vars} = signature} = binding)
       when vars != [] do
    bounds = Map.get(signature, :bounds, %{})

    mapping =
      Map.new(vars, fn name ->
        {name, if(Map.has_key?(bounds, name), do: Infer.fresh(), else: Infer.fresh_generic())}
      end)

    Enum.each(bounds, fn
      {_name, :Dynamic} -> :ok
      {name, bound} -> Infer.constrain(Map.fetch!(mapping, name), Type.substitute(bound, mapping))
    end)

    type = Type.substitute({:Fn, signature.args, signature.result}, mapping)

    %{binding | type: type}
    |> Map.put(
      :signature,
      %{signature | args: elem(type, 1), result: elem(type, 2), type_vars: []}
      |> Map.put(:generic_variables, Map.values(mapping))
    )
  end

  defp instantiate_binding(binding), do: binding

  defp constrain_definition(nil, _, _, _), do: :ok

  defp constrain_definition(variable, value, env, meta) do
    case Infer.constrain(binding_for(value, env).type, variable) do
      :ok ->
        :ok

      {:error, {a, b}} ->
        error(
          "definição recursiva incompatível: #{Type.format(a)} não é subtipo de #{Type.format(b)}",
          meta
        )
    end
  end

  defp check_composite_call(node, head, args, _members, :union, env, meta) do
    with {:ok, [checked_head | checked_args], _} <- check_call_arguments(head, args, env) do
      type = binding_for(checked_head, env).type

      members =
        case type do
          {:Union, members} -> members
          other -> [other]
        end

      call_union(node, head, checked_head, checked_args, members, env, meta)
    end
  end

  defp check_composite_call(%List{} = node, head, args, members, :intersection, env, meta) do
    members =
      Enum.map(members, fn
        {:Fn, args, result} -> %{args: args, result: result}
        signature -> signature
      end)

    if Enum.any?(members, &(&1 == :Dynamic)) do
      with {:ok, [checked_head | checked_args], _} <- check_call_arguments(head, args, env) do
        check_dynamic_call(node, checked_head, checked_args, env)
      end
    else
      check_overloaded_call(node, head, args, members, env, meta)
    end
  end

  defp call_union(node, head, checked_head, args, members, env, meta) do
    dynamic = :Dynamic in members
    concrete = Enum.reject(members, &(&1 == :Dynamic))
    actual = Enum.map(args, &binding_for(&1, env).type)

    if Enum.all?(concrete, &match?({:Fn, params, _} when length(params) == length(args), &1)) do
      pairs = Enum.flat_map(concrete, fn {:Fn, params, _} -> Enum.zip(actual, params) end)

      case constrain_arguments(pairs, meta) do
        :ok ->
          targets =
            Enum.reduce(concrete, Elixir.List.duplicate(:Unknown, length(args)), fn {:Fn, params,
                                                                                     _},
                                                                                    acc ->
              Enum.zip_with(acc, params, &Type.meet/2)
            end)

          narrowed_args = narrow_call_arguments(args, targets, %{}, env, %{})

          if dynamic do
            check_dynamic_call(node, checked_head, narrowed_args, env)
          else
            result = Type.union(Enum.map(concrete, fn {:Fn, _, result} -> result end))
            checked_call(node, checked_head, narrowed_args, result, env)
          end

        {:error, {actual, required, detail}} ->
          error(
            argument_error(head, actual, required, detail) <>
              " (argumentos incompatíveis com um membro da união)",
            meta
          )
      end
    else
      error("valor não pode ser chamado: membros ou aridades incompatíveis", meta)
    end
  end

  defp check_overloaded_call(%List{} = node, head, args, members, env, meta) do
    valid =
      members != [] and
        Enum.all?(members, fn
          %{args: parameters} -> length(parameters) == length(args)
          _ -> false
        end)

    if valid do
      with {:ok, [checked_head | checked_args], _} <- check_call_arguments(head, args, env) do
        matches =
          Enum.filter(members, fn %{args: parameters} = signature ->
            match?(
              {:ok, _, _},
              infer_type_variables_with_bounds(
                checked_args,
                parameters,
                env,
                Map.get(signature, :bounds, %{}),
                false,
                nil
              )
            )
          end)

        combinations = argument_combinations(Enum.map(checked_args, &binding_for(&1, env).type))

        covered =
          Enum.map(combinations, fn types ->
            Enum.find(members, fn %{args: parameters} = signature ->
              Enum.zip(types, parameters)
              |> Enum.all?(fn {actual, expected} ->
                bounded_subtype?(
                  actual,
                  substitute_inferred(expected, Map.get(signature, :bounds, %{})),
                  env
                )
              end)
            end)
          end)

        gradual =
          Enum.any?(checked_args, &Gradual.gradual?(binding_for(&1, env).type)) or
            Enum.any?(members, fn %{args: params} -> Enum.any?(params, &Gradual.gradual?/1) end)

        if gradual do
          check_gradual_overload(node, head, checked_head, checked_args, members, env, meta)
        else
          if matches != [] or Enum.all?(covered, & &1) do
            selected = if matches != [], do: [hd(matches)], else: Enum.uniq(covered)

            result =
              Type.union(
                Enum.map(selected, fn %{args: parameters, result: result} = signature ->
                  case infer_type_variables_with_bounds(
                         checked_args,
                         parameters,
                         env,
                         Map.get(signature, :bounds, %{}),
                         false,
                         nil
                       ) do
                    {:ok, substitutions, _} -> substitute_inferred(result, substitutions)
                    _ -> substitute_inferred(result, Map.get(signature, :bounds, %{}))
                  end
                end)
              )

            {:ok,
             %List{
               node
               | elements: [checked_head | checked_args],
                 meta: Map.put(meta, :result_type, result)
             }, env}
          else
            error("argumentos incompatíveis com a sobrecarga", meta)
          end
        end
      end
    else
      error("valor não pode ser chamado: membros ou aridades incompatíveis", meta)
    end
  end

  defp check_gradual_overload(node, head, checked_head, args, members, env, meta) do
    candidates =
      Enum.flat_map(members, fn member ->
        binding = %{type: {:Fn, member.args, member.result}, signature: member}
        %{signature: signature} = instantiate_binding(binding)
        pairs = solver_pairs(args, signature.args, signature, env, binding)

        Infer.probe(fn ->
          case constrain_arguments(pairs, meta) do
            :ok ->
              parameter_types = Enum.map(signature.args, &Gradual.runtime_parameter/1)
              result = Infer.runtime_type(signature.result)
              [{signature, pairs, {:Fn, parameter_types, result}}]

            {:error, _} ->
              []
          end
        end)
      end)

    case candidates do
      [] ->
        error("argumentos incompatíveis com a sobrecarga", meta)

      [{signature, pairs, _}] ->
        :ok = constrain_arguments(pairs, meta)
        result = if gradual_arithmetic?(head, pairs, env), do: :Dynamic, else: signature.result
        args = narrow_call_arguments(args, signature.args, signature, env, %{})
        checked_call(node, checked_head, args, result, env)

      [_ | _] ->
        signatures = Enum.map(candidates, &elem(&1, 2))
        result = Type.union(Enum.map(signatures, &elem(&1, 2)))
        checked_call(node, Gradual.narrow_overload(checked_head, signatures), args, result, env)
    end
  end

  defp argument_combinations([]), do: [[]]

  defp argument_combinations([type | rest]) do
    alternatives =
      case type do
        {:Union, types} -> types
        other -> [other]
      end

    for alternative <- alternatives, tail <- argument_combinations(rest), do: [alternative | tail]
  end

  defp check_call_arguments(head, args, env) do
    with {:ok, checked_head, _} <- check(head, env, :expression) do
      args
      |> Enum.with_index()
      |> Enum.reduce_while({:ok, [checked_head], env}, fn {arg, _index},
                                                          {:ok, checked, current_env} ->
        case check(arg, current_env, :expression) do
          {:ok, rewritten, next_env} -> {:cont, {:ok, checked ++ [rewritten], next_env}}
          {:error, _} = error -> {:halt, error}
        end
      end)
    end
  end

  defp infer_fn_signature(params, body, env) do
    arguments = Enum.map(params, fn %Identifier{name: name} -> Env.get_var(env, name).type end)
    result = body |> Elixir.List.last() |> binding_for(env) |> Map.fetch!(:type)

    {:ok,
     %{
       args: arguments,
       result: result,
       bounds: %{},
       display_type: Infer.describe({:Fn, arguments, result})
     }}
  end

  defp resolve_type_operand(node, env, _scope) do
    case parse_type(node, env) do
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
             {:ok, next_let_env} <- bind_name(name, let_env, binding_for(rewritten_val, let_env)) do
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

  defp call_binding(%Identifier{meta: %{checked_binding: binding}}, _env), do: binding
  defp call_binding(%Identifier{name: name}, env), do: Env.get_var(env, name)
  defp call_binding(expr, env), do: binding_for(expr, env)

  defp check_type_name(%Identifier{name: name, meta: meta}, env) do
    cond do
      name == :Any ->
        removed_any(meta)

      name in @reserved_names ->
        error("nome de tipo reservado: #{name}", meta)

      Env.has_var?(env, name) ->
        error("nome de tipo coincide com variável: #{name}", meta)

      Map.has_key?(env.types, {env.current_module, name}) ->
        error("tipo já declarado: #{name}", meta)

      true ->
        :ok
    end
  end

  defp check_type_parameter(%Identifier{name: name, meta: meta} = parameter, env) do
    if name in @type_operators do
      cond do
        Env.has_var?(env, name) -> error("nome de tipo coincide com variável: #{name}", meta)
        Env.has_type?(env, name) -> error("tipo já declarado: #{name}", meta)
        true -> :ok
      end
    else
      check_type_name(parameter, env)
    end
  end

  defp bind_forall_parameters(parameters, env) do
    Enum.reduce_while(parameters, {:ok, env, []}, fn
      %Identifier{name: name} = parameter, {:ok, current_env, names} ->
        case check_type_parameter(parameter, current_env) do
          :ok ->
            {:cont, {:ok, Env.put_type(current_env, name, {:type_var, name}), [name | names]}}

          {:error, _} = error ->
            {:halt, error}
        end

      %List{elements: [%Identifier{name: name} = parameter, bound]}, {:ok, current_env, names} ->
        with :ok <- check_type_parameter(parameter, current_env),
             {:ok, parsed_bound} <- parse_type(bound, current_env) do
          next_env =
            current_env
            |> Env.put_type(name, {:type_var, name})
            |> Env.put_type_bound(name, parsed_bound)

          {:cont, {:ok, next_env, [name | names]}}
        else
          {:error, _} = error -> {:halt, error}
        end

      _, _ ->
        {:halt, {:error, "parâmetro de forall inválido"}}
    end)
    |> case do
      {:ok, type_env, names} -> {:ok, type_env, Enum.reverse(names)}
      error -> error
    end
  end

  defp check_sequence(forms, env, scope) do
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
          binding_for(no, no_env).type == :Never ->
            Env.put_var(env, name, Env.get_var(yes_env, name))

          binding_for(yes, yes_env).type == :Never ->
            Env.put_var(env, name, Env.get_var(no_env, name))

          true ->
            env
        end

      _ ->
        env
    end
  end

  defp continuation_env(_, env), do: env

  defp bind_fn_params(%Tuple{elements: params, meta: tuple_meta}, env) do
    case tuple_meta[:variadic] do
      nil ->
        bind_param_types(params, Elixir.List.duplicate(@unknown_binding, length(params)), env)

      fixed_count ->
        bindings =
          Elixir.List.duplicate(@unknown_binding, fixed_count) ++
            [%{type: {:List, :Unknown}, arity: :unknown}]

        bind_param_types(params, bindings, env)
    end
  end

  defp bind_fn_params(%Tuple{elements: params, meta: tuple_meta}, env, types) do
    if tuple_meta[:variadic] do
      {:error, "spec de função variádica ainda não é suportada"}
    else
      bindings = Enum.map(types, &%{type: &1, arity: arity_for_type(&1)})
      bind_param_types(params, bindings, env)
    end
  end

  defp bind_param_types(params, bindings, env) do
    params
    |> Enum.zip(bindings)
    |> Enum.reduce_while({:ok, env}, fn
      {%Identifier{} = name, binding}, {:ok, current_env} ->
        Infer.name_parameter(binding.type, name.name)

        case bind_name(name, current_env, binding) do
          {:ok, next_env} -> {:cont, {:ok, next_env}}
          {:error, _} = error -> {:halt, error}
        end

      {non_id, _binding}, _acc ->
        meta = if is_struct(non_id) and is_map(non_id.meta), do: non_id.meta, else: %{}
        {:halt, error("parâmetros devem ser identificadores", meta)}
    end)
  end

  defp bind_name(%Identifier{name: name, meta: meta}, env, binding) do
    cond do
      name == :Any -> removed_any(meta)
      name in @reserved_names -> error("identificador reservado #{name}", meta)
      Map.has_key?(env.vars, name) -> error("declaração duplicada de #{name}", meta)
      Env.has_type?(env, name) -> error("nome de variável coincide com tipo: #{name}", meta)
      true -> {:ok, Env.put_var(env, name, binding)}
    end
  end

  defp binding_for(%List{meta: %{result_type: type}}, _env),
    do: %{type: type, arity: arity_for_type(type)}

  defp binding_for(
         %List{elements: [%Identifier{name: :fn} | _], meta: %{inferred_signature: signature}},
         _env
       ) do
    binding = binding_with_signature(@unknown_binding, signature)

    case signature do
      %{variadic_fixed: count} -> %{binding | arity: {:at_least, count}}
      _ -> binding
    end
  end

  defp binding_for(
         %List{
           elements: [%Identifier{name: :fn}, %Tuple{elements: params, meta: tmeta} = tup | body]
         },
         env
       ) do
    result =
      case bind_fn_params(tup, Env.new(env)) do
        {:ok, fn_env} ->
          body |> Elixir.List.last() |> binding_for(fn_env) |> Map.fetch!(:type)

        {:error, _} ->
          :Unknown
      end

    case tmeta[:variadic] do
      nil ->
        %{
          type: {:Fn, Elixir.List.duplicate(:Unknown, length(params)), result},
          arity: length(params)
        }

      fixed_count ->
        param_types = Elixir.List.duplicate(:Unknown, fixed_count) ++ [{:List, :Unknown}]

        %{
          type: {:Fn, param_types, result},
          arity: {:at_least, fixed_count}
        }
    end
  end

  defp binding_for(
         %List{elements: [%Identifier{name: :let}, %Tuple{elements: []} | body]},
         env
       ) do
    binding_for(Elixir.List.last(body), Env.new(env))
  end

  defp binding_for(
         %List{
           elements: [
             %Identifier{name: :let},
             %Tuple{elements: bindings} | body
           ]
         },
         env
       ) do
    pairs = Enum.chunk_every(bindings, 2)

    let_env =
      Enum.reduce_while(pairs, {:ok, Env.new(env)}, fn
        [%Identifier{} = name, value], {:ok, current_env} ->
          case bind_name(name, current_env, binding_for(value, current_env)) do
            {:ok, next_env} -> {:cont, {:ok, next_env}}
            {:error, _} -> {:halt, :error}
          end

        _, _acc ->
          {:halt, :error}
      end)

    case let_env do
      {:ok, final_let_env} -> binding_for(Elixir.List.last(body), final_let_env)
      :error -> @unknown_binding
    end
  end

  defp binding_for(
         %List{elements: [%Identifier{name: :if}, _condition, yes, no], meta: meta},
         env
       )
       when not is_map_key(meta, :result_type) do
    yes_binding = binding_for(yes, env)
    no_binding = binding_for(no, env)

    if yes_binding == no_binding do
      yes_binding
    else
      type = list_element_type([yes_binding.type, no_binding.type])

      %{type: type, arity: arity_for_type(type)}
    end
  end

  defp binding_for(%List{elements: [%Identifier{name: name} | _]} = node, _env)
       when name == :_unsafe_ffi do
    case ffi_target(node) do
      {:ok, _, _, arity} ->
        %{type: {:Fn, Elixir.List.duplicate(:Unknown, arity), :Unknown}, arity: arity}

      :error ->
        @unknown_binding
    end
  end

  defp binding_for(%AST.Literal{type: :Key, value: value}, _env),
    do: %{type: {:Symbol, value}, arity: :unknown}

  defp binding_for(%AST.Literal{type: :Type}, _env),
    do: %{type: :Unknown, arity: :unknown}

  defp binding_for(%AST.Literal{type: type}, _env) when type in [:Int, :Float, :Str],
    do: %{type: type, arity: :unknown}

  defp binding_for(%Tuple{elements: elements}, env) do
    types = Enum.map(elements, &tuple_element_type(&1, env))
    %{type: {:Tuple, types}, arity: :unknown}
  end

  defp binding_for(%AST.Map{pairs: pairs}, env) do
    pairs
    |> Enum.reduce_while({:ok, %{}}, fn
      {%AST.Literal{type: :Key, value: key}, value}, {:ok, fields} ->
        value_type = value |> binding_for(env) |> Map.fetch!(:type)
        {:cont, {:ok, Map.put(fields, key, value_type)}}

      _, {:ok, _} ->
        {:halt, :unknown}
    end)
    |> case do
      {:ok, fields} -> %{type: {:Map, fields}, arity: :unknown}
      :unknown -> %{type: :Map, arity: :unknown}
    end
  end

  defp binding_for(%Identifier{meta: %{checked_binding: binding}}, _env), do: binding

  defp binding_for(%Identifier{name: name}, env) do
    case forward_binding(env, name) || Env.get_var(env, name) do
      %{type: _, arity: _} = binding -> binding
      _ -> @unknown_binding
    end
  end

  defp binding_for(
         %List{elements: [%Identifier{name: :"<:"}, type1, type2]},
         env
       ) do
    case {parse_type(type1, env), parse_type(type2, env)} do
      {{:ok, t1}, {:ok, t2}} ->
        val = Type.subtype?(t1, t2)
        %{type: {:Symbol, val}, arity: :unknown}

      _ ->
        %{type: {:Union, [{:Symbol, true}, {:Symbol, false}]}, arity: :unknown}
    end
  end

  defp binding_for(%List{elements: [%Identifier{name: name} | args]}, env) do
    binding = Env.get_var(env, name)

    case function_signature(binding) do
      %{args: parameters, result: type} = signature ->
        case infer_type_variables(
               args,
               parameters,
               env,
               Map.get(signature, :bounds, %{}),
               Map.get(binding, :ffi_unwrap, false),
               Map.get(signature, :variadic_fixed)
             ) do
          {:ok, substitutions} ->
            result_type = Type.substitute(type, substitutions)
            %{type: result_type, arity: arity_for_type(result_type)}

          {:error, _} ->
            @unknown_binding
        end

      _ ->
        @unknown_binding
    end
  end

  defp binding_for(_value, _env), do: @unknown_binding

  defp arity_for_type({:Fn, arguments, _result}), do: length(arguments)
  defp arity_for_type(_type), do: :unknown

  defp function_signature(%{signature: signature}), do: signature

  defp function_signature(%{type: {:Fn, arguments, result}}),
    do: %{args: arguments, result: result}

  defp function_signature(_binding), do: nil

  defp list_element_type([]), do: :Unknown

  defp list_element_type(types) do
    alternatives =
      types
      |> Enum.flat_map(fn
        {:Union, members} -> members
        type -> [type]
      end)
      |> Enum.reject(&(&1 == :Never))
      |> Enum.uniq()

    cond do
      alternatives == [] -> :Never
      :Unknown in alternatives -> :Unknown
      length(alternatives) == 1 -> hd(alternatives)
      true -> {:Union, alternatives}
    end
  end

  defp tuple_element_type(element, env), do: element |> binding_for(env) |> Map.fetch!(:type)

  defp binding_with_signature(binding, nil), do: binding

  defp binding_with_signature(binding, %{args: arguments, result: result} = signature) do
    %{
      binding
      | type: substitute_inferred({:Fn, arguments, result}, Map.get(signature, :bounds, %{})),
        arity: length(arguments)
    }
    |> Map.delete(:scheme)
    |> Map.put(:signature, signature)
  end

  defp binding_with_signature(binding, type) do
    %{binding | type: type, arity: arity_for_type(type)}
    |> Map.drop([:scheme, :signature])
  end

  defp ffi_target(%List{elements: [%Identifier{name: @foreign_guard}, raw]}),
    do: raw_ffi_target(raw)

  defp ffi_target(value), do: raw_ffi_target(value)

  defp raw_ffi_target(%List{
         elements: [
           %Identifier{name: :_unsafe_ffi},
           %AST.Literal{type: :Key, value: mod},
           %AST.Literal{type: :Key, value: fun},
           %AST.Literal{type: :Int, value: arity}
         ]
       })
       when is_atom(mod) and is_atom(fun) and arity in 0..255,
       do: {:ok, mod, fun, arity}

  defp raw_ffi_target(_), do: :error

  defp public_ffi_name(@foreign_guard), do: :_ffi
  defp public_ffi_name(name), do: name

  defp invalid_ffi(name, meta),
    do: error("forma #{name} inválida: esperado módulo, função e aridade não negativa", meta)

  defp annotate_ffi_binding(binding, value) do
    case ffi_target(value) do
      {:ok, Core.AST, function, 1} ->
        literal_type = Map.get(%{int: :Int, float: :Float, str: :Str, key: :Symbol}, function)

        case {binding.type, binding[:signature], literal_type} do
          {{:Fn, args, _}, %{} = signature, type} when not is_nil(type) ->
            result = {:AstLiteral, type}
            %{binding | type: {:Fn, args, result}, signature: %{signature | result: result}}

          _ ->
            binding
        end

      {:ok, module, _, _} when module not in [Core.AST, Midfield.TypeCase] ->
        case value do
          %List{elements: [%Identifier{name: @foreign_guard}, _]} ->
            Map.put(binding, :ffi_unwrap, true)

          _ ->
            binding
        end

      _ ->
        binding
    end
  end

  defp read_spec(%List{elements: [%Identifier{name: :spec}, %Identifier{} = name, type]}, env) do
    cond do
      name.name == :Any ->
        removed_any(name.meta)

      name.name in @reserved_names ->
        error("identificador reservado #{name.name}", name.meta)

      Env.lookup(env, :defs, {env.current_module, name.name}) ->
        error("spec de #{name.name} deve vir antes do def", name.meta)

      true ->
        declared_type =
          case type do
            %List{elements: [%Identifier{name: name} | _]}
            when name in [:forall, :->] ->
              parse_signature(type, env)

            _ ->
              parse_type(type, env)
          end

        with {:ok, parsed_type} <- declared_type do
          case combine_specs(Env.get_module_type(env, {:spec, name.name}), parsed_type) do
            {:ok, combined} -> {:ok, name.name, combined}
            :error -> error("specs de #{name.name} exigem funções com a mesma aridade", name.meta)
          end
        end
    end
  end

  defp read_spec(%List{meta: meta}, _env), do: error("spec inválida", meta)

  defp combine_specs(nil, type), do: {:ok, type}
  defp combine_specs(type, type), do: {:ok, type}

  defp combine_specs(previous, next) do
    members = spec_members(previous) ++ spec_members(next)

    case members do
      [first | _] ->
        arity = spec_arity(first)

        if is_integer(arity) and Enum.all?(members, &(spec_arity(&1) == arity)),
          do: {:ok, {:Intersection, Enum.uniq(members)}},
          else: :error

      _ ->
        :error
    end
  end

  defp spec_arity({:Fn, args, _}), do: length(args)
  defp spec_arity(%{args: args}), do: length(args)
  defp spec_arity(_), do: nil

  defp spec_members(%{args: args, result: result} = signature) do
    if Map.get(signature, :type_vars, []) == [], do: [{:Fn, args, result}], else: [signature]
  end

  defp spec_members({:Intersection, members}), do: members
  defp spec_members(type), do: [type]

  defp parse_signature(
         %List{elements: [%Identifier{name: :forall}, %Tuple{elements: variables}, signature]},
         env
       ) do
    with {:ok, type_env, names} <- bind_forall_parameters(variables, Env.new(env)),
         {:ok, parsed} <- parse_signature(signature, type_env) do
      bounds =
        Map.new(names, fn name -> {name, Env.get_type_bound(type_env, name)} end)
        |> Map.reject(fn {_name, bound} -> is_nil(bound) end)

      {:ok, parsed |> Map.put(:type_vars, names) |> Map.put(:bounds, bounds)}
    end
  end

  defp parse_signature(
         %List{elements: [%Identifier{name: :forall}, %Identifier{} = variable, signature]},
         env
       ) do
    with :ok <- check_type_parameter(variable, env),
         {:ok, parsed} <-
           parse_signature(
             signature,
             Env.new(env) |> Env.put_type(variable.name, {:type_var, variable.name})
           ) do
      {:ok, parsed |> Map.put(:type_vars, [variable.name]) |> Map.put(:bounds, %{})}
    end
  end

  defp parse_signature(
         %List{
           elements: [
             %Identifier{name: :->},
             %Tuple{elements: args},
             %List{
               elements: [
                 %Identifier{name: :Narrows},
                 %AST.Literal{type: :Int, value: value},
                 %AST.Literal{type: :Int, value: type}
               ],
               meta: meta
             }
           ]
         },
         env
       ) do
    if env.current_module == :Prelude and env.file == @prelude_file and
         value in 0..(length(args) - 1)//1 and type in 0..(length(args) - 1)//1 and value != type do
      with {:ok, types} <- parse_types(args, env) do
        bool = {:Union, [{:Symbol, true}, {:Symbol, false}]}
        {:ok, %{args: types, result: bool, predicate: {value, type}}}
      end
    else
      error("assinatura de predicado inválida ou fora do Prelude", meta)
    end
  end

  defp parse_signature(
         %List{elements: [%Identifier{name: :->}, %Tuple{elements: args}, result]},
         env
       ) do
    with {:ok, argument_types} <- parse_types(args, env),
         {:ok, result_type} <- parse_type(result, env) do
      {:ok, %{args: argument_types, result: result_type}}
    end
  end

  defp parse_signature(type, _env), do: error("assinatura de função inválida", type.meta)

  defp parse_types(types, env) do
    Enum.reduce_while(types, {:ok, []}, fn type, {:ok, collected} ->
      case parse_type(type, env) do
        {:ok, parsed} -> {:cont, {:ok, [parsed | collected]}}
        {:error, _} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, reversed} -> {:ok, Enum.reverse(reversed)}
      error -> error
    end
  end

  @doc "Verifica se o tipo t1 é subtipo de t2."
  def subtype?(t1_expr, t2_expr, env) do
    with {:ok, t1} <- parse_type(t1_expr, env),
         {:ok, t2} <- parse_type(t2_expr, env) do
      {:ok, Type.subtype?(t1, t2)}
    end
  end

  defp parse_type_definition(
         %List{elements: [%Identifier{name: :forall}, %Tuple{elements: parameters}, body]},
         env
       ) do
    with {:ok, type_env, names} <- bind_forall_parameters(parameters, Env.new(env)),
         {:ok, parsed_body} <- parse_type(body, type_env) do
      bounds =
        Map.new(names, fn name -> {name, Env.get_type_bound(type_env, name)} end)
        |> Map.reject(fn {_name, bound} -> is_nil(bound) end)

      {:ok, %{params: names, bounds: bounds, body: parsed_body}}
    end
  end

  defp parse_type_definition(type, env), do: parse_type(type, env)

  defp removed_any(meta), do: error("Any foi removido; use Unknown ou Dynamic", meta)

  def parse_type(%Identifier{name: :Any, meta: meta}, _env), do: removed_any(meta)

  def parse_type(%List{elements: [%Identifier{name: :Any} | _], meta: meta}, _env),
    do: removed_any(meta)

  def parse_type(:Any, _env), do: removed_any(%{})

  def parse_type(type, _env) when is_atom(type) or (is_tuple(type) and not is_struct(type)),
    do: {:ok, type}

  def parse_type(%Identifier{name: name}, _env) when name in @primitive_types, do: {:ok, name}

  def parse_type(%Identifier{name: name, meta: meta}, env) do
    case Env.get_type(env, name) do
      nil -> error("tipo não declarado: #{name}", meta)
      %{params: _} -> error("tipo genérico #{name} exige argumentos", meta)
      type -> {:ok, type}
    end
  end

  def parse_type(%List{elements: [%Identifier{name: :List}, element]}, env) do
    with {:ok, type} <- parse_type(element, env), do: {:ok, {:List, type}}
  end

  def parse_type(
        %List{elements: [%Identifier{name: :->}, %Tuple{elements: arguments}, result]},
        env
      ) do
    with {:ok, argument_types} <- parse_types(arguments, env),
         {:ok, result_type} <- parse_type(result, env) do
      {:ok, {:Fn, argument_types, result_type}}
    end
  end

  def parse_type(%List{elements: [%Identifier{name: :U} | alternatives]}, env) do
    with {:ok, types} <- parse_types(alternatives, env), do: {:ok, Type.union(types)}
  end

  def parse_type(%List{elements: [%Identifier{name: :&} | requirements], meta: meta}, env) do
    if requirements == [] do
      error("interseção de tipos precisa de requisitos", meta)
    else
      with {:ok, types} <- parse_types(requirements, env), do: {:ok, {:Intersection, types}}
    end
  end

  def parse_type(%List{elements: [%Identifier{name: name} | arguments], meta: meta}, env) do
    case Env.get_type(env, name) do
      %{params: parameters, body: body} = alias_type ->
        if length(arguments) == length(parameters) do
          with {:ok, types} <- parse_types(arguments, env) do
            with :ok <-
                   check_alias_bounds(
                     parameters,
                     types,
                     Map.get(alias_type, :bounds, %{}),
                     env,
                     meta
                   ) do
              substitutions = parameters |> Enum.zip(types) |> Map.new()
              {:ok, Type.substitute(body, substitutions)}
            end
          end
        else
          error("tipo #{name} espera #{length(parameters)} argumento(s)", meta)
        end

      nil ->
        error("tipo não declarado: #{name}", meta)

      _ ->
        error("tipo #{name} não aceita argumentos", meta)
    end
  end

  def parse_type(%Tuple{elements: elements}, env) do
    with {:ok, types} <- parse_types(elements, env), do: {:ok, {:Tuple, types}}
  end

  def parse_type(%AST.Map{pairs: pairs}, env) do
    Enum.reduce_while(pairs, {:ok, %{}}, fn
      {%AST.Literal{type: :Key, value: key}, value}, {:ok, types} ->
        case parse_type(value, env) do
          {:ok, type} -> {:cont, {:ok, Map.put(types, key, type)}}
          {:error, _} = error -> {:halt, error}
        end

      _, {:ok, _} ->
        {:halt, {:error, "chaves de tipos de mapa devem ser símbolos"}}
    end)
    |> case do
      {:ok, types} -> {:ok, {:Map, types}}
      error -> error
    end
  end

  def parse_type(%AST.Literal{type: :Type, value: type}, _env),
    do: {:ok, type}

  def parse_type(%AST.Literal{type: :Key, value: name}, _env),
    do: {:ok, {:Symbol, name}}

  def parse_type(type, _env) do
    meta = if is_struct(type) or is_map(type), do: Map.get(type, :meta, %{}), else: %{}
    error("tipo desconhecido ou ainda não suportado", meta)
  end

  defp check_alias_bounds(parameters, types, bounds, env, meta) do
    parameters
    |> Enum.zip(types)
    |> Enum.reduce_while({:ok, %{}}, fn {name, type}, {:ok, substitutions} ->
      case Map.get(bounds, name) do
        nil ->
          {:cont, {:ok, Map.put(substitutions, name, type)}}

        bound ->
          required = Type.substitute(bound, substitutions)

          if bounded_subtype?(type, required, env) do
            {:cont, {:ok, Map.put(substitutions, name, type)}}
          else
            {:halt,
             error(
               "tipo #{Type.format(type)} não satisfaz o limite de #{name}: #{Type.format(required)}",
               meta
             )}
          end
      end
    end)
    |> case do
      {:ok, _substitutions} -> :ok
      error -> error
    end
  end

  defp check_definition_value(value, env, signature, name, meta) do
    with {:ok, checked, env} <- check_declared_value(value, env, signature, meta) do
      {:ok, annotate_foreign_contract(checked, signature, name), env}
    end
  end

  defp annotate_foreign_contract(
         %List{elements: [%Identifier{name: :_unsafe_ffi} | _]} = node,
         signature,
         name
       ),
       do: %{node | meta: Map.merge(node.meta, %{ffi_signature: signature, ffi_name: name})}

  defp annotate_foreign_contract(
         %List{elements: [%Identifier{name: @foreign_guard} = head, raw]} = node,
         signature,
         name
       ),
       do: %{node | elements: [head, annotate_foreign_contract(raw, signature, name)]}

  defp annotate_foreign_contract(node, _signature, _name), do: node

  defp check_declared_value(value, env, {:Intersection, members}, meta) do
    if Enum.all?(members, &is_integer(spec_arity(&1))) do
      check_overload_definition(value, env, members, meta)
    else
      check_declared_expression(value, env, {:Intersection, members}, meta)
    end
  end

  defp check_declared_value(value, env, nil, _meta), do: check(value, env, :expression)

  defp check_declared_value(
         %List{elements: [%Identifier{name: name} | _]} = value,
         env,
         %{args: argument_types},
         meta
       )
       when name in [@foreign_guard, :_unsafe_ffi] do
    public_name = public_ffi_name(name)

    case ffi_target(value) do
      {:ok, _, _, arity} when arity == length(argument_types) ->
        {:ok, value, env}

      {:ok, _, _, _} ->
        error("quantidade de parâmetros não corresponde à aridade do #{public_name}", meta)

      :error ->
        invalid_ffi(public_name, meta)
    end
  end

  defp check_declared_value(
         %List{elements: [%Identifier{name: name} | _]} = value,
         env,
         {:Fn, args, result},
         meta
       )
       when name in [@foreign_guard, :_unsafe_ffi],
       do: check_declared_value(value, env, %{args: args, result: result}, meta)

  defp check_declared_value(
         %List{elements: [%Identifier{name: name} | _]},
         _env,
         _type,
         meta
       )
       when name in [@foreign_guard, :_unsafe_ffi],
       do: error("spec de FFI exige uma assinatura de função", meta)

  defp check_declared_value(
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
      with {:ok, fn_env} <- bind_fn_params(tup, Env.new(env), argument_types),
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

  defp check_declared_value(value, env, %{args: args, result: result}, meta) do
    expected = {:Fn, args, result}

    with {:ok, checked, _} <- check(value, env, :expression) do
      actual = binding_for(checked, env).type

      if Gradual.gradual?(actual) and Gradual.constrain(actual, expected) == :ok,
        do: {:ok, Gradual.narrow(checked, actual, expected), env},
        else: error("spec de função requer um valor fn", meta)
    end
  end

  defp check_declared_value(value, env, expected, meta),
    do: check_declared_expression(value, env, expected, meta)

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
    with {:ok, rewritten, _} <- check(value, env, :expression) do
      actual = rewritten |> binding_for(env) |> Map.fetch!(:type)

      if bounded_subtype?(actual, expected, env) or
           ((Gradual.gradual?(actual) or Gradual.gradual?(expected)) and
              Gradual.constrain(actual, expected) == :ok),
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

    with {:ok, checked_prefix, next_env} <- check_sequence(prefix, env, :local),
         {:ok, checked_last, final_env} <- check(last, next_env, scope) do
      {:ok, checked_prefix ++ [checked_last], final_env}
    end
  end

  defp check_result_type(body, env, expected, meta) do
    actual = body |> Elixir.List.last() |> binding_for(env) |> Map.fetch!(:type)

    if Gradual.constrain(actual, expected) == :ok or bounded_subtype?(actual, expected, env),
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

  defp call_name(%Identifier{name: name}), do: name
  defp call_name(_head), do: "função"

  defp infer_type_variables(arguments, expected_types, env, bounds, unwrap?, variadic_fixed) do
    case infer_type_variables_with_bounds(
           arguments,
           expected_types,
           env,
           bounds,
           unwrap?,
           variadic_fixed
         ) do
      {:ok, substitutions, _limits} -> {:ok, substitutions}
      error -> error
    end
  end

  defp infer_type_variables_with_bounds(
         arguments,
         expected_types,
         env,
         bounds,
         unwrap?,
         variadic_fixed
       ) do
    pairs =
      case variadic_fixed do
        nil ->
          Enum.zip(arguments, expected_types)

        fixed_count ->
          {fixed, rest} = Enum.split(arguments, fixed_count)
          fixed_pairs = Enum.zip(fixed, Enum.take(expected_types, fixed_count))

          if rest == [] do
            fixed_pairs
          else
            element_types =
              Enum.map(rest, fn argument ->
                argument |> binding_for(env) |> Map.fetch!(:type) |> unwrap_ffi_argument(unwrap?)
              end)

            rest_type = {:List, list_element_type(element_types)}
            fixed_pairs ++ [{{:variadic_rest, rest_type}, Enum.at(expected_types, fixed_count)}]
          end
      end

    pairs
    |> Enum.reduce_while({:ok, %{}, %{}}, fn {argument, expected}, {:ok, substitutions, limits} ->
      actual =
        case argument do
          {:variadic_rest, type} -> type
          node -> node |> binding_for(env) |> Map.fetch!(:type) |> unwrap_ffi_argument(unwrap?)
        end

      case match_with_inference(actual, expected, substitutions, limits, bounds, env) do
        {:ok, next, next_limits} -> {:cont, {:ok, next, next_limits}}
        {:error, _} -> {:halt, {:error, {actual, expected}}}
      end
    end)
  end

  defp unwrap_ffi_argument({:AstLiteral, type}, true), do: type
  defp unwrap_ffi_argument(type, _), do: type

  defp match_with_inference(
         actual,
         {:type_var, name} = expected,
         substitutions,
         limits,
         bounds,
         env
       ) do
    if Env.infer_types?(env) and inferred_var?(actual) do
      {:type_var, inferred} = actual
      upper = Map.get(bounds, name)

      with {:ok, limits} <- add_inferred_bound(limits, inferred, upper) do
        case Map.fetch(substitutions, name) do
          :error ->
            {:ok, Map.put(substitutions, name, actual), limits}

          {:ok, chosen} ->
            chosen = substitute_inferred(chosen, substitutions)

            cond do
              chosen == actual ->
                {:ok, substitutions, limits}

              inferred_var?(chosen) ->
                {:ok, Map.put(substitutions, inferred, chosen), limits}

              not is_nil(upper) and bounded_subtype?(chosen, upper, env) ->
                {:ok, Map.put(substitutions, name, upper), limits}

              true ->
                {:ok, Map.put(substitutions, inferred, chosen), limits}
            end
        end
      end
    else
      case Map.fetch(substitutions, name) do
        {:ok, chosen} ->
          if inferred_var?(chosen) and not is_nil(Map.get(bounds, name)) do
            {:type_var, inferred} = chosen
            upper = Map.fetch!(bounds, name)

            if bounded_subtype?(actual, upper, env) do
              with {:ok, limits} <- add_inferred_bound(limits, inferred, upper) do
                {:ok, Map.put(substitutions, name, upper), limits}
              end
            else
              {:error, {actual, expected}}
            end
          else
            case match_type(actual, expected, substitutions, bounds, env) do
              {:ok, next} -> {:ok, next, limits}
              error -> error
            end
          end

        _ ->
          case match_type(actual, expected, substitutions, bounds, env) do
            {:ok, next} -> {:ok, next, limits}
            error -> error
          end
      end
    end
  end

  defp match_with_inference({:List, a}, {:List, b}, substitutions, limits, bounds, env),
    do: match_with_inference(a, b, substitutions, limits, bounds, env)

  defp match_with_inference(
         {:Tuple, actual},
         {:Tuple, expected},
         substitutions,
         limits,
         bounds,
         env
       )
       when length(actual) == length(expected) do
    Enum.zip(actual, expected)
    |> Enum.reduce_while({:ok, substitutions, limits}, fn {a, b}, {:ok, subs, lim} ->
      case match_with_inference(a, b, subs, lim, bounds, env) do
        {:ok, _, _} = ok -> {:cont, ok}
        error -> {:halt, error}
      end
    end)
  end

  defp match_with_inference({:Map, actual}, {:Map, expected}, substitutions, limits, bounds, env) do
    Enum.reduce_while(expected, {:ok, substitutions, limits}, fn {key, required},
                                                                 {:ok, subs, lim} ->
      case Map.fetch(actual, key) do
        {:ok, field} ->
          case match_with_inference(field, required, subs, lim, bounds, env) do
            {:ok, _, _} = ok -> {:cont, ok}
            error -> {:halt, error}
          end

        :error ->
          {:halt, {:error, {{:Map, actual}, {:Map, expected}}}}
      end
    end)
  end

  defp match_with_inference(actual, expected, substitutions, limits, bounds, env) do
    if Env.infer_types?(env) and inferred_var?(actual) and expected != :Unknown do
      {:type_var, name} = actual
      variables = type_variables(expected) |> Enum.uniq()

      fresh =
        Map.new(variables, fn var ->
          {var, {:type_var, {:inferred, System.unique_integer([:positive]), 0}}}
        end)

      limits =
        Enum.reduce(variables, limits, fn var, acc ->
          case Map.get(bounds, var) do
            nil ->
              acc

            upper ->
              {:type_var, fresh_name} = Map.fetch!(fresh, var)
              Map.put(acc, fresh_name, substitute_inferred(upper, fresh))
          end
        end)

      {:ok, Map.put(substitutions, name, substitute_inferred(expected, fresh)), limits}
    else
      case match_type(actual, expected, substitutions, bounds, env) do
        {:ok, next} -> {:ok, next, limits}
        error -> error
      end
    end
  end

  defp type_variables({:type_var, name}), do: [name]
  defp type_variables({:Map, fields}), do: Enum.flat_map(Map.values(fields), &type_variables/1)
  defp type_variables({:Fn, args, result}), do: Enum.flat_map(args ++ [result], &type_variables/1)

  defp type_variables({tag, values}) when tag in [:Tuple, :Union, :Intersection],
    do: Enum.flat_map(values, &type_variables/1)

  defp type_variables({:List, value}), do: type_variables(value)
  defp type_variables(_), do: []

  defp inferred_var?({:type_var, {:inferred, _, _}}), do: true
  defp inferred_var?(_), do: false

  defp add_inferred_bound(limits, _name, nil), do: {:ok, limits}

  defp add_inferred_bound(limits, name, upper) do
    case Map.fetch(limits, name) do
      :error ->
        {:ok, Map.put(limits, name, upper)}

      {:ok, old} when old == upper ->
        {:ok, limits}

      {:ok, old} ->
        cond do
          Type.subtype?(old, upper) -> {:ok, limits}
          Type.subtype?(upper, old) -> {:ok, Map.put(limits, name, upper)}
          true -> {:error, {old, upper}}
        end
    end
  end

  defp substitute_inferred(type, substitutions),
    do: substitute_inferred(type, substitutions, MapSet.new())

  defp substitute_inferred({:type_var, name} = type, substitutions, seen) do
    if MapSet.member?(seen, name) do
      type
    else
      case Map.fetch(substitutions, name) do
        {:ok, next} -> substitute_inferred(next, substitutions, MapSet.put(seen, name))
        :error -> type
      end
    end
  end

  defp substitute_inferred({:List, member}, substitutions, seen),
    do: {:List, substitute_inferred(member, substitutions, seen)}

  defp substitute_inferred({:Tuple, members}, substitutions, seen),
    do: {:Tuple, Enum.map(members, &substitute_inferred(&1, substitutions, seen))}

  defp substitute_inferred({:Fn, arguments, result}, substitutions, seen),
    do:
      {:Fn, Enum.map(arguments, &substitute_inferred(&1, substitutions, seen)),
       substitute_inferred(result, substitutions, seen)}

  defp substitute_inferred({:Union, members}, substitutions, seen),
    do: {:Union, Enum.map(members, &substitute_inferred(&1, substitutions, seen))}

  defp substitute_inferred({:Map, fields}, substitutions, seen),
    do:
      {:Map,
       Map.new(fields, fn {key, value} ->
         {key, substitute_inferred(value, substitutions, seen)}
       end)}

  defp substitute_inferred({:Intersection, members}, substitutions, seen),
    do: {:Intersection, Enum.map(members, &substitute_inferred(&1, substitutions, seen))}

  defp substitute_inferred(type, _substitutions, _seen), do: type

  defp match_type(actual, {:type_var, name} = expected, substitutions, bounds, env) do
    upper = Map.get(bounds, name)

    case Map.fetch(substitutions, name) do
      {:ok, bound} ->
        cond do
          bounded_subtype?(actual, bound, env) ->
            {:ok, substitutions}

          not is_nil(upper) and bounded_subtype?(bound, upper, env) and
              bounded_subtype?(actual, upper, env) ->
            {:ok, Map.put(substitutions, name, upper)}

          true ->
            {:error, {actual, expected}}
        end

      :error ->
        if is_nil(upper) or bounded_subtype?(actual, upper, env),
          do: {:ok, Map.put(substitutions, name, actual)},
          else: {:error, {actual, expected}}
    end
  end

  defp match_type({:List, actual}, {:List, expected}, substitutions, bounds, env),
    do: match_type(actual, expected, substitutions, bounds, env)

  defp match_type({:Tuple, actual}, {:Tuple, expected}, substitutions, bounds, env)
       when length(actual) == length(expected) do
    actual
    |> Enum.zip(expected)
    |> Enum.reduce_while({:ok, substitutions}, fn {element, required}, {:ok, current} ->
      case match_type(element, required, current, bounds, env) do
        {:ok, next} -> {:cont, {:ok, next}}
        {:error, _} = error -> {:halt, error}
      end
    end)
  end

  defp match_type({:Map, actual}, {:Map, expected}, substitutions, bounds, env) do
    Enum.reduce_while(expected, {:ok, substitutions}, fn {key, required}, {:ok, current} ->
      case Map.fetch(actual, key) do
        {:ok, field_type} ->
          case match_type(field_type, required, current, bounds, env) do
            {:ok, next} -> {:cont, {:ok, next}}
            {:error, _} = error -> {:halt, error}
          end

        :error ->
          {:halt, {:error, {{:Map, actual}, {:Map, expected}}}}
      end
    end)
  end

  defp match_type(actual, expected, substitutions, _bounds, env) do
    if bounded_subtype?(actual, expected, env),
      do: {:ok, substitutions},
      else: {:error, {actual, expected}}
  end

  defp bounded_subtype?({:type_var, name} = actual, expected, env) do
    actual == expected or
      case Env.get_type_bound(env, name) do
        nil -> Type.subtype?(actual, expected)
        bound -> Type.subtype?(bound, expected)
      end
  end

  defp bounded_subtype?(actual, expected, _env), do: Type.subtype?(actual, expected)

  defp check_arity(%Identifier{name: name}, actual, env, meta) do
    case forward_binding(env, name) || Env.get_var(env, name) do
      %{arity: expected} when is_integer(expected) and expected != actual ->
        error("#{name} espera #{expected} argumento(s), recebeu #{actual}", meta)

      %{arity: {:at_least, minimum}} when actual < minimum ->
        error("#{name} espera ao menos #{minimum} argumento(s), recebeu #{actual}", meta)

      _ ->
        :ok
    end
  end

  defp check_arity(%List{} = function, actual, env, meta) do
    case binding_for(function, env) do
      %{arity: expected} when is_integer(expected) and expected != actual ->
        error("função anônima espera #{expected} argumento(s), recebeu #{actual}", meta)

      %{arity: {:at_least, minimum}} when actual < minimum ->
        error("função anônima espera ao menos #{minimum} argumento(s), recebeu #{actual}", meta)

      _ ->
        :ok
    end
  end

  defp check_arity(_function, _actual, _env, _meta), do: :ok

  defp check_callability(head, env, meta) do
    case binding_for(head, env) do
      %{type: {:Fn, _, _}} -> :ok
      %{type: {:infer, _}} -> :ok
      %{type: type} when type in [:Never, :Dynamic] -> :ok
      %{type: type} -> error("valor do tipo #{Type.format(type)} não pode ser chamado", meta)
      _ -> error("valor sem tipo de função não pode ser chamado", meta)
    end
  end

  defp error(message, meta) when is_map(meta),
    do:
      {:error,
       "#{message} na linha #{Map.get(meta, :line, "?")}" <>
         if(meta[:macro], do: " (na expansão de #{meta[:macro]})", else: "")}

  defp error(message, _meta), do: {:error, message}
end
