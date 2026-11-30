defmodule Midfield.TypeChecker do
  @moduledoc "Valida identificadores, aridades e assinaturas de funções na AST expandida."

  alias Core.AST
  alias Core.AST.{Identifier, List, Tuple}
  alias Core.Env
  alias Core.Type

  @compiler_keywords [:"def-macro", :"def-module", :unquote, :"unquote-splicing", :quote]
  @special_forms [
    :"<:",
    :def,
    :fn,
    :let,
    :if,
    :typecase,
    :spec,
    :"def-type",
    :_ffi
  ]
  @primitive_types Type.primitive_types()
  @type_operators [:U, :&]
  @reserved_names @compiler_keywords ++ @special_forms ++ @primitive_types ++ @type_operators
  @unknown_binding %{type: :Any, arity: :unknown}

  def run(%AST.Module{} = module, env) do
    with {:ok, checked_forms, checked_env} <- check_module_forms(module.body, env) do
      {:ok, %AST.Module{module | body: checked_forms}, checked_env}
    else
      {:error, message} -> {:error, with_file(message, env)}
    end
  end

  def run(ast, env) do
    with {:ok, rewritten, checked_env} <- check(ast, env, :module) do
      {:ok, rewritten, checked_env}
    else
      {:error, message} -> {:error, with_file(message, env)}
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
    with {:ok, rewritten, next_env} <- check(form, env, :module),
         {:ok, checked_rest, final_env} <- check_module_forms(rest, next_env) do
      items = if is_nil(rewritten), do: checked_rest, else: [rewritten | checked_rest]
      {:ok, items, final_env}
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

        value_env =
          case value do
            %List{elements: [%Identifier{name: :fn}, %Tuple{elements: params, meta: tmeta} | _]}
            when is_nil(signature) ->
              parameter_types =
                Enum.with_index(params)
                |> Enum.map(fn {_, index} ->
                  variable = {:type_var, {:inferred, System.unique_integer([:positive]), index}}

                  if tmeta[:variadic] == index,
                    do: {:List, variable},
                    else: variable
                end)

              return_type = {:type_var, {:inferred, System.unique_integer([:positive]), :return}}

              provisional =
                binding_with_signature(
                  binding,
                  %{args: parameter_types, result: return_type, bounds: %{}}
                )

              provisional =
                if is_integer(tmeta[:variadic]),
                  do: %{provisional | arity: {:at_least, tmeta[:variadic]}},
                  else: provisional

              %{Env.new(env) | infer_parameters: parameter_types}
              |> Env.put_def(name.name, provisional)

            %List{elements: [%Identifier{name: :fn}, %Tuple{} | _]} ->
              Env.new(env) |> Env.put_def(name.name, binding)

            _ ->
              env
          end

        with {:ok, rewritten_value, _} <-
               check_declared_value(value, value_env, signature, name.meta) do
          final_binding =
            if is_nil(signature), do: binding_for(rewritten_value, env), else: binding

          checked_meta =
            case function_signature(final_binding) do
              %{args: _, result: _} = function_type ->
                Map.put(node.meta, :function_signature, function_type)

              _ ->
                node.meta
            end

          {:ok, %List{node | elements: [head, name, rewritten_value], meta: checked_meta},
           Env.put_def(env, name.name, final_binding)}
        end
    end
  end

  defp check(%List{elements: [%Identifier{name: :def} | _]} = node, _env, _scope),
    do: error("declaração def fora do módulo ou inválida", node.meta)

  defp check(
         %List{elements: [%Identifier{name: :fn}, %Tuple{elements: params} | _]} = node,
         env,
         {:expected, {:Fn, args, result}}
       )
       when length(params) == length(args) do
    check_declared_value(node, env, %{args: args, result: result}, node.meta)
  end

  defp check(
         %List{elements: [%Identifier{name: :fn} = head, %Tuple{} = params_tuple | body]} = node,
         env,
         _scope
       ) do
    parameter_types =
      case env.infer_parameters do
        types when is_list(types) and length(types) == length(params_tuple.elements) ->
          types

        _ ->
          Enum.with_index(params_tuple.elements)
          |> Enum.map(fn {_, index} ->
            variable = {:type_var, {:inferred, System.unique_integer([:positive]), index}}

            if params_tuple.meta[:variadic] == index,
              do: {:List, variable},
              else: variable
          end)
      end

    bindings = Enum.map(parameter_types, &%{type: &1, arity: :unknown})

    with {:ok, fn_env} <- bind_param_types(params_tuple.elements, bindings, Env.new(env)),
         fn_env = %{fn_env | infer_types: true},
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
    with {:ok, [c, t, e], _} <-
           check_sequence([cond_expr, then_expr, else_expr], env, :expression) do
      {:ok, %List{node | elements: [head, c, t, e]}, env}
    end
  end

  defp check(%List{elements: [%Identifier{name: :if} | _], meta: meta}, _env, _scope),
    do: error("if espera exatamente 3 argumentos", meta)

  defp check(
         %List{elements: [%Identifier{name: :typecase}, value | branches]} = node,
         env,
         _scope
       ) do
    with {:ok, checked_value, _} <- check(value, env, :expression),
         {:ok, alternatives} <-
           typecase_alternatives(binding_for(checked_value, env), node.meta),
         {:ok, checked_branches, patterns, results} <-
           check_typecase_branches(branches, alternatives, env),
         :ok <- check_typecase_coverage(alternatives, patterns, node.meta) do
      result_type = list_element_type(results)

      {:ok,
       %List{
         node
         | elements: [%Identifier{name: :typecase}, checked_value | checked_branches],
           meta: Map.put(node.meta, :result_type, result_type)
       }, env}
    end
  end

  defp check(%List{elements: [%Identifier{name: :typecase} | _]} = node, _env, _scope),
    do: error("typecase espera expressão e ramos", node.meta)

  defp check(
         %List{
           elements: [
             %Identifier{name: :_ffi},
             %AST.Literal{type: :Key},
             %AST.Literal{type: :Key},
             %AST.Literal{type: :Int, value: arity}
           ]
         } = node,
         env,
         _scope
       )
       when arity >= 0,
       do: {:ok, node, env}

  defp check(%List{elements: [%Identifier{name: :_ffi} | _]} = node, _env, _scope),
    do: error("forma _ffi inválida: esperado módulo, função e aridade não negativa", node.meta)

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
            %Identifier{name: :_ffi, meta: meta},
            %AST.Literal{type: :Key, value: :"Elixir.Core.Type", meta: meta},
            %AST.Literal{type: :Key, value: :subtype?, meta: meta},
            %AST.Literal{type: :Int, value: 2, meta: meta}
          ],
          meta: meta
        }

        call_node = %List{
          elements: [ffi_node, rewritten1, rewritten2],
          meta: meta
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
    with :ok <- check_pending_definition(head, env),
         :ok <- check_callability(head, env, meta),
         :ok <- check_arity(head, length(args), env, meta),
         {:ok, [rewritten_head | rewritten_args], _} <-
           check_call_arguments(head, args, env),
         {:ok, substitutions, limits} <-
           check_argument_types(rewritten_head, rewritten_args, env, meta) do
      signature = function_signature(call_binding(rewritten_head, env))
      substitutions = infer_empty_rest_from_context(signature, substitutions, scope)

      type =
        case signature do
          %{result: result} = signature ->
            defaults =
              Enum.reduce(Map.get(signature, :type_vars, []), substitutions, fn name, current ->
                Map.put_new(current, name, :Any)
              end)

            substitute_inferred(result, defaults)

          _ ->
            :Any
        end

      annotated_meta =
        meta
        |> Map.put(:inferred_substitutions, substitutions)
        |> Map.put(:inferred_bounds, limits)
        |> Map.put(:result_type, type)

      {:ok, %List{node | elements: [rewritten_head | rewritten_args], meta: annotated_meta}, env}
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
    cond do
      name in @special_forms ->
        error("identificador não declarado: #{name}", meta)

      pending_local_spec?(env, name) ->
        error("identificador usado antes da definição: #{name}", meta)

      not Env.has_var?(env, name) ->
        error("identificador não declarado: #{name}", meta)

      true ->
        {:ok, node, env}
    end
  end

  defp check(%AST.Literal{} = node, env, _scope), do: {:ok, node, env}

  defp typecase_alternatives(%{type: {:Union, _}} = binding, _meta),
    do: {:ok, typecase_members(binding)}

  defp typecase_alternatives(_type, meta),
    do: error("typecase exige uma expressão de tipo união", meta)

  defp flatten_union({:Union, members}), do: Enum.flat_map(members, &flatten_union/1)
  defp flatten_union(type), do: [type]

  defp typecase_members(%{typecase_members: members}), do: members

  defp typecase_members(binding) do
    Enum.map(flatten_union(binding.type), fn type ->
      %{type: type, signature: Map.get(binding, :signature)}
    end)
  end

  defp check_typecase_branches(branches, alternatives, env) do
    Enum.reduce_while(branches, {:ok, [], [], []}, fn
      %List{elements: [%Identifier{name: :case} = head, type, %Identifier{} = name | body]} =
          branch,
      {:ok, checked, patterns, results}
      when body != [] ->
        with {:ok, pattern} <- parse_type(type, env),
             :ok <- check_typecase_possible(alternatives, pattern, branch.meta),
             refined = typecase_refinement(alternatives, pattern),
             {:ok, branch_env} <-
               bind_name(name, Env.new(env), %{type: refined, arity: arity_for_type(refined)}),
             {:ok, checked_body, checked_env} <- check_sequence(body, branch_env, :local) do
          result =
            checked_body |> Elixir.List.last() |> binding_for(checked_env) |> Map.fetch!(:type)

          checked_type = %AST.Literal{type: :Type, value: pattern, meta: type.meta}
          checked_branch = %List{branch | elements: [head, checked_type, name | checked_body]}

          {:cont, {:ok, [checked_branch | checked], [pattern | patterns], [result | results]}}
        else
          {:error, _} = error -> {:halt, error}
        end

      %List{} = branch, _acc ->
        {:halt, error("ramo de typecase exige case, tipo, nome e corpo", branch.meta)}

      other, _acc ->
        {:halt, error("ramo inválido de typecase", other.meta)}
    end)
    |> case do
      {:ok, checked, patterns, results} ->
        {:ok, Enum.reverse(checked), Enum.reverse(patterns), Enum.reverse(results)}

      error ->
        error
    end
  end

  defp check_typecase_possible(alternatives, pattern, meta) do
    if Enum.any?(alternatives, &typecase_overlap?(&1, pattern)),
      do: :ok,
      else: error("ramo impossível de typecase: #{inspect(pattern)}", meta)
  end

  defp typecase_overlap?(
         %{type: {:Fn, _, _}, signature: %{args: _, result: _} = signature},
         {:Fn, _, _} = pattern
       ),
       do: Type.function_matches?(signature, pattern)

  defp typecase_overlap?(%{type: type}, pattern), do: Type.overlap?(type, pattern)

  defp typecase_refinement(alternatives, pattern) do
    alternatives
    |> Enum.filter(&typecase_overlap?(&1, pattern))
    |> Enum.map(fn %{type: alternative} ->
      cond do
        Type.subtype?(alternative, pattern) -> alternative
        Type.subtype?(pattern, alternative) -> pattern
        true -> pattern
      end
    end)
    |> list_element_type()
  end

  defp check_typecase_coverage(alternatives, patterns, meta) do
    if Enum.all?(alternatives, fn %{type: alternative} ->
         Enum.any?(patterns, &Type.subtype?(alternative, &1))
       end),
       do: :ok,
       else: error("typecase não cobre todas as alternativas da união", meta)
  end

  defp pending_local_spec?(env, name) do
    not is_nil(Env.get_module_type(env, {:spec, name})) and
      is_nil(Env.lookup(env, :defs, {env.current_module, name}))
  end

  defp check_pending_definition(%Identifier{name: name, meta: meta}, env) do
    if pending_local_spec?(env, name),
      do: error("identificador usado antes da definição: #{name}", meta),
      else: :ok
  end

  defp check_pending_definition(_head, _env), do: :ok

  defp check_call_arguments(head, args, env) do
    with {:ok, checked_head, _} <- check(head, env, :expression) do
      parameter_types =
        case function_signature(call_binding(head, env)) do
          %{args: types} -> types
          _ -> []
        end

      args
      |> Enum.with_index()
      |> Enum.reduce_while({:ok, [checked_head], env}, fn {arg, index},
                                                          {:ok, checked, current_env} ->
        scope =
          case {Enum.at(parameter_types, index), arg} do
            {{:Fn, expected_args, _} = type,
             %List{elements: [%Identifier{name: :fn}, %Tuple{elements: params} | _]}}
            when length(expected_args) == length(params) ->
              {:expected, type}

            {{:List, _} = type, %List{}} ->
              {:expected, type}

            _ ->
              :expression
          end

        case check(arg, current_env, scope) do
          {:ok, rewritten, next_env} -> {:cont, {:ok, checked ++ [rewritten], next_env}}
          {:error, _} = error -> {:halt, error}
        end
      end)
    end
  end

  defp infer_empty_rest_from_context(
         %{result: {:List, {:type_var, name}}},
         substitutions,
         {:expected, {:List, element}}
       ) do
    Map.put_new(substitutions, name, element)
  end

  defp infer_empty_rest_from_context(_signature, substitutions, _scope),
    do: substitutions

  defp infer_fn_signature(params, body, fn_env) do
    with {:ok, substitutions, bounds} <- collect_inference(body),
         arguments =
           Enum.map(params, fn %Identifier{name: name} ->
             fn_env
             |> Env.get_var(name)
             |> Map.fetch!(:type)
             |> substitute_inferred(substitutions)
           end),
         result =
           body
           |> Elixir.List.last()
           |> binding_for(fn_env)
           |> Map.fetch!(:type)
           |> substitute_inferred(substitutions),
         :ok <- validate_inferred_bounds(substitutions, bounds, fn_env) do
      variables = Enum.uniq(Enum.flat_map(arguments ++ [result], &inferred_variables/1))

      remaining_bounds =
        Map.new(variables, fn name -> {name, Map.get(bounds, name)} end)
        |> Map.reject(fn {_name, bound} -> is_nil(bound) end)

      {:ok, %{args: arguments, result: result, type_vars: variables, bounds: remaining_bounds}}
    end
  end

  defp collect_inference(nodes) do
    nodes
    |> inference_metadata()
    |> Enum.reduce_while({:ok, %{}, %{}}, fn {substitutions, bounds},
                                             {:ok, all_substitutions, all_bounds} ->
      local = Map.filter(substitutions, fn {name, _} -> inferred_name?(name) end)

      duplicates =
        Enum.find(local, fn {name, value} ->
          Map.has_key?(all_substitutions, name) and all_substitutions[name] != value
        end)

      if duplicates do
        {:halt, {:error, "inferência de tipos incompatível no corpo da função"}}
      else
        merged_bounds =
          Enum.reduce_while(bounds, {:ok, all_bounds}, fn {name, upper}, {:ok, current} ->
            case add_inferred_bound(current, name, upper) do
              {:ok, next} -> {:cont, {:ok, next}}
              {:error, _} -> {:halt, {:error, "limites de tipos incompatíveis"}}
            end
          end)

        case merged_bounds do
          {:ok, next_bounds} ->
            {:cont, {:ok, Map.merge(all_substitutions, local), next_bounds}}

          error ->
            {:halt, error}
        end
      end
    end)
  end

  defp inference_metadata(nodes) when is_list(nodes),
    do: Enum.flat_map(nodes, &inference_metadata/1)

  defp inference_metadata(%List{elements: elements, meta: meta}) do
    own = {Map.get(meta, :inferred_substitutions, %{}), Map.get(meta, :inferred_bounds, %{})}
    [own | inference_metadata(elements)]
  end

  defp inference_metadata(%Tuple{elements: elements}), do: inference_metadata(elements)

  defp inference_metadata(%AST.Map{pairs: pairs}) do
    Enum.flat_map(pairs, fn {key, value} ->
      inference_metadata(key) ++ inference_metadata(value)
    end)
  end

  defp inference_metadata(_), do: []

  defp inferred_name?({:inferred, _, _}), do: true
  defp inferred_name?(_), do: false

  defp inferred_variables({:type_var, name}), do: if(inferred_name?(name), do: [name], else: [])
  defp inferred_variables({:List, element}), do: inferred_variables(element)
  defp inferred_variables({:Tuple, elements}), do: Enum.flat_map(elements, &inferred_variables/1)
  defp inferred_variables({:Union, elements}), do: Enum.flat_map(elements, &inferred_variables/1)

  defp inferred_variables({:Fn, args, result}),
    do: Enum.flat_map(args ++ [result], &inferred_variables/1)

  defp inferred_variables(_), do: []

  defp validate_inferred_bounds(substitutions, bounds, env) do
    Enum.reduce_while(bounds, :ok, fn {name, upper}, :ok ->
      case substitute_inferred({:type_var, name}, substitutions) do
        {:type_var, ^name} ->
          {:cont, :ok}

        {:type_var, other} = type ->
          other_bound = Map.get(bounds, other) || Env.get_type_bound(env, other)

          if not is_nil(other_bound) and Type.subtype?(other_bound, upper),
            do: {:cont, :ok},
            else:
              {:halt, {:error, "tipo inferido #{inspect(type)} não satisfaz #{inspect(upper)}"}}

        type ->
          if bounded_subtype?(type, upper, env),
            do: {:cont, :ok},
            else:
              {:halt, {:error, "tipo inferido #{inspect(type)} não satisfaz #{inspect(upper)}"}}
      end
    end)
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

  defp call_binding(%Identifier{name: name}, env), do: Env.get_var(env, name)
  defp call_binding(expr, env), do: binding_for(expr, env)

  defp check_type_name(%Identifier{name: name, meta: meta}, env) do
    cond do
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
        {:ok, rewritten, next_env} -> {:cont, {:ok, [rewritten | acc], next_env}}
        {:error, _} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, reversed, final_env} -> {:ok, Enum.reverse(reversed), final_env}
      error -> error
    end
  end

  defp bind_fn_params(%Tuple{elements: params, meta: tuple_meta}, env) do
    case tuple_meta[:variadic] do
      nil ->
        bind_param_types(params, Elixir.List.duplicate(@unknown_binding, length(params)), env)

      fixed_count ->
        bindings =
          Elixir.List.duplicate(@unknown_binding, fixed_count) ++
            [%{type: {:List, :Any}, arity: :unknown}]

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
      name in @reserved_names -> error("identificador reservado #{name}", meta)
      Map.has_key?(env.vars, name) -> error("declaração duplicada de #{name}", meta)
      Env.has_type?(env, name) -> error("nome de variável coincide com tipo: #{name}", meta)
      true -> {:ok, Env.put_var(env, name, binding)}
    end
  end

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
          :Any
      end

    case tmeta[:variadic] do
      nil ->
        %{
          type: {:Fn, Elixir.List.duplicate(:Any, length(params)), result},
          arity: length(params)
        }

      fixed_count ->
        param_types = Elixir.List.duplicate(:Any, fixed_count) ++ [{:List, :Any}]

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

  defp binding_for(%List{elements: [%Identifier{name: :if}, _condition, yes, no]}, env) do
    yes_binding = binding_for(yes, env)
    no_binding = binding_for(no, env)

    if yes_binding == no_binding do
      yes_binding
    else
      type = list_element_type([yes_binding.type, no_binding.type])

      %{
        type: type,
        arity: arity_for_type(type),
        typecase_members: typecase_members(yes_binding) ++ typecase_members(no_binding)
      }
    end
  end

  defp binding_for(
         %List{
           elements: [
             %Identifier{name: :_ffi},
             _,
             _,
             %AST.Literal{type: :Int, value: arity}
           ]
         },
         _env
       )
       when arity >= 0,
       do: %{type: {:Fn, Elixir.List.duplicate(:Any, arity), :Any}, arity: arity}

  defp binding_for(%AST.Literal{type: :Key, value: value}, _env),
    do: %{type: {:Symbol, value}, arity: :unknown}

  defp binding_for(%AST.Literal{type: :Type}, _env),
    do: %{type: :Any, arity: :unknown}

  defp binding_for(%AST.Literal{type: type}, _env) when type in [:Int, :Float, :Str],
    do: %{type: type, arity: :unknown}

  defp binding_for(%List{meta: %{result_type: type}}, _env),
    do: %{type: type, arity: arity_for_type(type)}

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

  defp binding_for(%Identifier{name: name}, env) do
    case Env.get_var(env, name) do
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

  defp list_element_type([]), do: :Any

  defp list_element_type(types) do
    alternatives =
      types
      |> Enum.flat_map(fn
        {:Union, members} -> members
        type -> [type]
      end)
      |> Enum.uniq()

    cond do
      :Any in alternatives -> :Any
      length(alternatives) == 1 -> hd(alternatives)
      true -> {:Union, alternatives}
    end
  end

  defp tuple_element_type(element, env), do: element |> binding_for(env) |> Map.fetch!(:type)

  defp binding_with_signature(binding, nil), do: binding

  defp binding_with_signature(binding, %{args: arguments, result: result} = signature) do
    %{binding | type: {:Fn, arguments, result}, arity: length(arguments)}
    |> Map.put(:signature, signature)
  end

  defp binding_with_signature(binding, type) do
    %{binding | type: type, arity: arity_for_type(type)}
  end

  defp annotate_ffi_binding(
         binding,
         %List{
           elements: [
             %Identifier{name: :_ffi},
             %AST.Literal{value: module},
             %AST.Literal{value: function},
             %AST.Literal{value: 1}
           ]
         }
       )
       when module == Core.AST do
    literal_type = Map.get(%{int: :Int, float: :Float, str: :Str, key: :Symbol}, function)

    if literal_type do
      {:Fn, args, _result} = binding.type
      result = {:AstLiteral, literal_type}
      updated = %{binding | type: {:Fn, args, result}}

      case Map.get(updated, :signature) do
        nil -> updated
        signature -> Map.put(updated, :signature, %{signature | result: result})
      end
    else
      binding
    end
  end

  defp annotate_ffi_binding(
         binding,
         %List{elements: [%Identifier{name: :_ffi}, %AST.Literal{value: module} | _]}
       )
       when module != Core.AST,
       do: Map.put(binding, :ffi_unwrap, true)

  defp annotate_ffi_binding(binding, _value), do: binding

  defp read_spec(%List{elements: [%Identifier{name: :spec}, %Identifier{} = name, type]}, env) do
    cond do
      name.name in @reserved_names ->
        error("identificador reservado #{name.name}", name.meta)

      Env.lookup(env, :defs, {env.current_module, name.name}) ->
        error("spec de #{name.name} deve vir antes do def", name.meta)

      Env.get_module_type(env, {:spec, name.name}) ->
        error("spec duplicada de #{name.name}", name.meta)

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
          {:ok, name.name, parsed_type}
        end
    end
  end

  defp read_spec(%List{meta: meta}, _env), do: error("spec inválida", meta)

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

  def parse_type(%List{elements: [%Identifier{name: :U} | alternatives], meta: meta}, env) do
    if alternatives == [] do
      error("união de tipos precisa de alternativas", meta)
    else
      with {:ok, types} <- parse_types(alternatives, env), do: {:ok, {:Union, types}}
    end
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
               "tipo #{inspect(type)} não satisfaz o limite de #{name}: #{inspect(required)}",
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

  defp check_declared_value(value, env, nil, _meta), do: check(value, env, :expression)

  defp check_declared_value(
         %List{elements: [%Identifier{name: :_ffi} | _]} = value,
         env,
         %{args: argument_types},
         meta
       ) do
    with {:ok, rewritten, _} <- check(value, env, :expression) do
      %{arity: arity} = binding_for(value, env)

      if arity == length(argument_types),
        do: {:ok, rewritten, env},
        else: error("quantidade de parâmetros não corresponde à aridade do _ffi", meta)
    end
  end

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
             Enum.reduce(Map.get(signature, :bounds, %{}), fn_env, fn {name, bound}, acc ->
               Env.put_type_bound(acc, name, bound)
             end),
           {:ok, rewritten_body, checked_env} <-
             check_declared_body(body, fn_env, result_type),
           :ok <- check_result_type(rewritten_body, checked_env, result_type, meta) do
        {:ok,
         %List{
           node
           | elements: [head, tup | rewritten_body],
             meta: Map.put(node.meta, :inferred_signature, signature)
         }, env}
      end
    end
  end

  defp check_declared_value(_value, _env, %{args: _, result: _}, meta),
    do: error("spec de função requer um valor fn", meta)

  defp check_declared_value(value, env, expected, meta) do
    with {:ok, rewritten, _} <- check(value, env, :expression) do
      actual = rewritten |> binding_for(env) |> Map.fetch!(:type)

      if bounded_subtype?(actual, expected, env),
        do: {:ok, rewritten, env},
        else:
          error(
            "valor declarado tem tipo #{inspect(actual)}, esperado #{inspect(expected)}",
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

    if bounded_subtype?(actual, expected, env),
      do: :ok,
      else:
        error(
          "retorno da função tem tipo #{inspect(actual)}, esperado #{inspect(expected)}",
          meta
        )
  end

  defp check_argument_types(head, args, env, meta) do
    binding = call_binding(head, env)

    case function_signature(binding) do
      %{args: expected_types} = signature ->
        case infer_type_variables_with_bounds(
               args,
               expected_types,
               env,
               Map.get(signature, :bounds, %{}),
               Map.get(binding, :ffi_unwrap, false),
               Map.get(signature, :variadic_fixed)
             ) do
          {:ok, substitutions, limits} ->
            {:ok, substitutions, limits}

          {:error, {actual, expected}} ->
            error(
              "argumento de #{call_name(head)} tem tipo #{inspect(actual)}, esperado #{inspect(expected)}",
              meta
            )
        end

      _ ->
        {:ok, %{}, %{}}
    end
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
        {:error, _} = error -> {:halt, error}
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

  defp match_with_inference(actual, expected, substitutions, limits, bounds, env) do
    if Env.infer_types?(env) and inferred_var?(actual) and expected != :Any do
      {:type_var, name} = actual
      {:ok, Map.put(substitutions, name, expected), limits}
    else
      case match_type(actual, expected, substitutions, bounds, env) do
        {:ok, next} -> {:ok, next, limits}
        error -> error
      end
    end
  end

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
    case Env.get_var(env, name) do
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
      %{type: type} when type in [:Int, :Float, :Str, :Symbol, :Tuple, :Map, :List] ->
        error("valor do tipo #{inspect(type)} não pode ser chamado", meta)

      %{type: {type, _}} when type in [:Symbol, :Tuple, :Map, :List] ->
        error("valor do tipo #{inspect(type)} não pode ser chamado", meta)

      _ ->
        :ok
    end
  end

  defp error(message, meta) when is_map(meta),
    do: {:error, "#{message} na linha #{Map.get(meta, :line, "?")}"}

  defp error(message, _meta), do: {:error, message}
end
