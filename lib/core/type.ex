defmodule Core.Type do
  @moduledoc """
  Regras puras da álgebra do sistema de tipos, verificação de subtipagem
  e reflexão de tipos em tempo de execução.

  Totalmente desacoplado de fases do compilador (`Midfield` e `Parser`).
  """

  @primitive_types [:Never, :Unknown, :Dynamic, :Int, :Float, :Symbol, :Str, :List, :Tuple, :Map]

  defmodule FunctionValue do
    @moduledoc "Função acompanhada da assinatura verificada pelo checker."
    defstruct [:callable, :signature, :host]
  end

  @doc "Formata um tipo na sintaxe Exil."
  def format(type) do
    {type, _names} = name_inference_variables(simplify_display(type), %{})
    format_type(type)
  end

  defp name_inference_variables({:infer, id}, names) do
    names =
      Map.put_new_lazy(names, id, fn ->
        index = map_size(names)
        letter = <<?A + rem(index, 26)>>
        if index < 26, do: letter, else: letter <> Integer.to_string(div(index, 26))
      end)

    {{:display_variable, Map.fetch!(names, id)}, names}
  end

  defp name_inference_variables(type, names) when is_tuple(type) do
    {parts, names} = Enum.map_reduce(Tuple.to_list(type), names, &name_inference_variables/2)
    {List.to_tuple(parts), names}
  end

  defp name_inference_variables(type, names) when is_list(type),
    do: Enum.map_reduce(type, names, &name_inference_variables/2)

  defp name_inference_variables(type, names) when is_map(type) do
    {fields, names} = Enum.map_reduce(Enum.sort(type), names, &name_inference_variables/2)
    {Map.new(fields), names}
  end

  defp name_inference_variables(type, names), do: {type, names}

  @doc false
  def simplify_display({:display_cycle, var}), do: var

  def simplify_display({:Union, members}) do
    members |> Enum.map(&simplify_display/1) |> union()
  end

  def simplify_display({:Intersection, members}) do
    members =
      members
      |> Enum.flat_map(fn
        {:Intersection, nested} -> Enum.map(nested, &simplify_display/1)
        other -> [simplify_display(other)]
      end)
      |> Enum.flat_map(fn
        {:Intersection, nested} -> nested
        other -> [other]
      end)
      |> Enum.uniq()

    # Uma interseção negativa com um elo em aberto ainda tem os limites
    # concretos exibíveis. O elo só é omitido na mensagem.
    known = Enum.reject(members, &match?({:infer, _}, &1))
    members = if known == [], do: members, else: known

    case Enum.reject(members, fn candidate ->
           Enum.any?(
             members,
             &(&1 != candidate and subtype?(&1, candidate) and
                 not subtype?(candidate, &1))
           )
         end) do
      [only] -> only
      normalized -> {:Intersection, normalized}
    end
  end

  def simplify_display(type), do: map_children(type, &simplify_display/1)

  defp format_type({:display_variable, name}), do: name
  defp format_type({:type_var, name}) when is_atom(name), do: Atom.to_string(name)
  defp format_type({:type_var, _}), do: "T"
  defp format_type({:Symbol, value}), do: ":#{Atom.to_string(value)}"
  defp format_type({:List, type}), do: "(List #{format_type(type)})"
  defp format_type({:Tuple, types}), do: "[#{Enum.map_join(types, " ", &format_type/1)}]"

  defp format_type({:Map, fields}) do
    "{" <>
      Enum.map_join(Enum.sort(fields), " ", fn {key, type} -> ":#{key} #{format_type(type)}" end) <>
      "}"
  end

  defp format_type({:Fn, args, result}),
    do: "(-> [#{Enum.map_join(args, " ", &format_type/1)}] #{format_type(result)})"

  defp format_type({tag, types}) when tag in [:Union, :Intersection] do
    op = if tag == :Union, do: "U", else: "&"
    "(#{op} #{Enum.map_join(types, " ", &format_type/1)})"
  end

  defp format_type({:Rec, {name, _}, _}), do: Atom.to_string(name)
  defp format_type({:Self, {name, _}}), do: Atom.to_string(name)
  defp format_type(type) when is_atom(type), do: Atom.to_string(type)
  defp format_type(_), do: "tipo desconhecido"

  @doc "Retorna a lista de tipos primitivos da linguagem."
  def primitive_types, do: @primitive_types

  @doc """
  Verifica se o tipo `actual` é subtipo de `expected`.
  """
  def subtype?(actual, expected), do: subtype?(actual, expected, MapSet.new())

  defp subtype?(:Dynamic, _, _seen), do: false
  defp subtype?(_, :Dynamic, _seen), do: false
  defp subtype?(:Never, _expected, _seen), do: true
  defp subtype?(_actual, :Unknown, _seen), do: true

  defp subtype?({:Union, alternatives}, expected, seen) do
    Enum.all?(alternatives, &subtype?(&1, expected, seen))
  end

  defp subtype?({:Rec, _, _} = actual, {:Rec, _, _} = expected, seen) do
    if MapSet.member?(seen, {actual, expected}) do
      true
    else
      subtype?(unfold(actual), unfold(expected), MapSet.put(seen, {actual, expected}))
    end
  end

  defp subtype?({:Rec, _, _} = actual, expected, seen) do
    if MapSet.member?(seen, {actual, expected}) do
      true
    else
      subtype?(unfold(actual), expected, MapSet.put(seen, {actual, expected}))
    end
  end

  defp subtype?(actual, {:Rec, _, _} = expected, seen) do
    if MapSet.member?(seen, {actual, expected}) do
      true
    else
      subtype?(actual, unfold(expected), MapSet.put(seen, {actual, expected}))
    end
  end

  defp subtype?(actual, {:Union, alternatives}, seen) do
    Enum.any?(alternatives, &subtype?(actual, &1, seen))
  end

  defp subtype?(actual, {:Intersection, requirements}, seen) do
    Enum.all?(requirements, &subtype?(actual, &1, seen))
  end

  defp subtype?({:Intersection, requirements}, {:Fn, [_], _} = expected, seen) do
    Enum.any?(requirements, &subtype?(&1, expected, seen)) or
      arrow_intersection_subtype?(requirements, expected)
  end

  defp subtype?({:Intersection, requirements}, expected, seen) do
    Enum.any?(requirements, &subtype?(&1, expected, seen)) or
      case merge_map_requirements(requirements) do
        {:ok, merged} -> subtype?({:Map, merged}, expected, seen)
        :error -> false
      end
  end

  defp subtype?({:Symbol, _value}, :Symbol, _seen), do: true

  defp subtype?({:Tuple, actual}, {:Tuple, expected}, seen) do
    length(actual) == length(expected) and
      Enum.zip(actual, expected)
      |> Enum.all?(fn {element, required} -> subtype?(element, required, seen) end)
  end

  defp subtype?({:Tuple, _elements}, :Tuple, _seen), do: true

  defp subtype?({:Map, actual}, {:Map, expected}, seen) do
    Enum.all?(expected, fn {key, required_type} ->
      case Map.fetch(actual, key) do
        {:ok, actual_type} -> subtype?(actual_type, required_type, seen)
        :error -> false
      end
    end)
  end

  defp subtype?({:Map, _fields}, :Map, _seen), do: true

  defp subtype?({:List, actual}, {:List, expected}, seen),
    do: subtype?(actual, expected, seen)

  defp subtype?({:List, _element}, :List, _seen), do: true

  defp subtype?({:Fn, actual_args, actual_result}, {:Fn, expected_args, expected_result}, seen) do
    length(actual_args) == length(expected_args) and
      Enum.zip(actual_args, expected_args)
      |> Enum.all?(fn {actual_arg, expected_arg} -> subtype?(expected_arg, actual_arg, seen) end) and
      subtype?(actual_result, expected_result, seen)
  end

  defp subtype?({:Fn, _arguments, _result}, :Fn, _seen), do: true

  defp subtype?(type, type, _seen), do: true
  defp subtype?(_actual, _expected, _seen), do: false

  @doc "Relação gradual simétrica e não transitiva, independente da subtipagem."
  def consistent?(left, right), do: assignable?(left, right) or assignable?(right, left)

  @doc false
  def assignable?(actual, expected), do: assignable?(actual, expected, MapSet.new())

  defp assignable?(:Dynamic, _, _seen), do: true
  defp assignable?(_, :Dynamic, _seen), do: true
  defp assignable?(t, t, _seen), do: true

  defp assignable?({:Union, members}, target, seen),
    do: Enum.all?(members, &assignable?(&1, target, seen))

  defp assignable?({:Rec, _, _} = actual, {:Rec, _, _} = expected, seen) do
    if MapSet.member?(seen, {actual, expected}) do
      true
    else
      assignable?(unfold(actual), unfold(expected), MapSet.put(seen, {actual, expected}))
    end
  end

  defp assignable?({:Rec, _, _} = actual, expected, seen) do
    if MapSet.member?(seen, {actual, expected}) do
      true
    else
      assignable?(unfold(actual), expected, MapSet.put(seen, {actual, expected}))
    end
  end

  defp assignable?(actual, {:Rec, _, _} = expected, seen) do
    if MapSet.member?(seen, {actual, expected}) do
      true
    else
      assignable?(actual, unfold(expected), MapSet.put(seen, {actual, expected}))
    end
  end

  defp assignable?(source, {:Union, members}, seen),
    do: Enum.any?(members, &assignable?(source, &1, seen))

  defp assignable?(source, {:Intersection, members}, seen),
    do: Enum.all?(members, &assignable?(source, &1, seen))

  defp assignable?({:Intersection, members} = source, target, seen),
    do: subtype?(source, target, seen) or Enum.any?(members, &assignable?(&1, target, seen))

  defp assignable?({:List, a}, {:List, b}, seen), do: assignable?(a, b, seen)

  defp assignable?({:Tuple, a}, {:Tuple, b}, seen) when length(a) == length(b),
    do: Enum.all?(Enum.zip(a, b), fn {x, y} -> assignable?(x, y, seen) end)

  defp assignable?({:Map, fields}, {:Map, expected}, seen) do
    Enum.all?(expected, fn {key, type} ->
      case Map.fetch(fields, key) do
        {:ok, actual} -> assignable?(actual, type, seen)
        :error -> false
      end
    end)
  end

  defp assignable?({:Fn, a, r}, {:Fn, b, s}, seen) when length(a) == length(b),
    do: assignable?({:Tuple, b}, {:Tuple, a}, seen) and assignable?(r, s, seen)

  defp assignable?(actual, expected, seen), do: subtype?(actual, expected, seen)

  @doc false
  def gradual?(:Dynamic), do: true
  def gradual?(type), do: any_child?(type, &gradual?/1)

  defp arrow_intersection_subtype?(requirements, {:Fn, [domain], result}) do
    if Enum.all?(requirements, &match?({:Fn, [_], _}, &1)) do
      arrows = Enum.map(requirements, fn {:Fn, [arg], ret} -> {arg, ret} end)

      subtype?(domain, union(Enum.map(arrows, &elem(&1, 0)))) and
        Enum.all?(subsets(arrows), fn subset ->
          rest = arrows -- subset

          rest == [] or subtype?(domain, union(Enum.map(subset, &elem(&1, 0)))) or
            subtype?(
              Enum.reduce(tl(rest), elem(hd(rest), 1), fn {_, ret}, acc -> meet(acc, ret) end),
              result
            )
        end)
    else
      false
    end
  end

  defp subsets([]), do: [[]]

  defp subsets([head | tail]) do
    rest = subsets(tail)
    rest ++ Enum.map(rest, &[head | &1])
  end

  @doc "Calcula um supertipo comum."
  def join(left, right) do
    cond do
      subtype?(left, right) -> right
      subtype?(right, left) -> left
      match?({:Fn, _, _}, left) and match?({:Fn, _, _}, right) -> join_functions(left, right)
      true -> union([left, right])
    end
  end

  defp join_functions({:Fn, a, r}, {:Fn, b, s}) when length(a) == length(b),
    do: {:Fn, Enum.zip_with(a, b, &meet/2), join(r, s)}

  defp join_functions(left, right), do: union([left, right])

  @doc "Converte um tipo testável no tipo observado em execução."
  def testable(type), do: testable(type, MapSet.new())

  defp testable(type, _seen) when type in [:Int, :Float, :Str, :Symbol, :List, :Tuple, :Map],
    do: {:ok, type}

  defp testable({:Symbol, _} = type, _seen), do: {:ok, type}

  defp testable({:Fn, args, _}, _seen),
    do: {:ok, {:Fn, Elixir.List.duplicate(:Never, length(args)), :Unknown}}

  defp testable({:List, element}, seen) do
    with {:ok, type} <- testable(element, seen), do: {:ok, {:List, type}}
  end

  defp testable({:Tuple, elements}, seen) do
    with {:ok, types} <- testable_many(elements, seen), do: {:ok, {:Tuple, types}}
  end

  defp testable({:Map, fields}, seen) do
    with {:ok, types} <- testable_many(Map.values(fields), seen) do
      {:ok, {:Map, Map.new(Enum.zip(Map.keys(fields), types))}}
    end
  end

  defp testable({:Union, members}, seen) do
    with {:ok, types} <- testable_many(members, seen), do: {:ok, union(types)}
  end

  defp testable({:Rec, key, body}, seen) do
    if MapSet.member?(seen, key) do
      {:ok, {:Self, key}}
    else
      with {:ok, checked} <- testable(body, MapSet.put(seen, key)),
           do: {:ok, {:Rec, key, checked}}
    end
  end

  defp testable({:Self, key} = self, seen) do
    if MapSet.member?(seen, key), do: {:ok, self}, else: :error
  end

  defp testable(_, _seen), do: :error

  defp testable_many(types, seen) do
    Enum.reduce_while(types, {:ok, []}, fn type, {:ok, acc} ->
      case testable(type, seen) do
        {:ok, checked} -> {:cont, {:ok, [checked | acc]}}
        :error -> {:halt, :error}
      end
    end)
    |> case do
      {:ok, reversed} -> {:ok, Enum.reverse(reversed)}
      :error -> :error
    end
  end

  @doc "Interseção conservadora com distribuição sobre uniões."
  def refine(type, pattern), do: refine(type, pattern, MapSet.new())

  defp refine(:Never, _, _seen), do: :Never
  defp refine(_, :Never, _seen), do: :Never
  defp refine(type, type, _seen), do: type

  defp refine(:Dynamic, {:Fn, _, _} = arity_check, _seen),
    do: {:Intersection, [:Dynamic, arity_check]}

  defp refine(:Dynamic, {:Rec, _, _} = pattern, _seen), do: pattern

  defp refine(:Dynamic, {:Union, patterns}, seen),
    do: union(Enum.map(patterns, &refine(:Dynamic, &1, seen)))

  defp refine(:Dynamic, pattern, _seen), do: refine_dynamic_members(pattern)
  defp refine({:infer, _}, pattern, _seen), do: pattern

  defp refine({:Union, members}, pattern, seen),
    do: union(Enum.map(members, &refine(&1, pattern, seen)))

  defp refine(type, {:Union, patterns}, seen),
    do: union(Enum.map(patterns, &refine(type, &1, seen)))

  defp refine({:Intersection, members}, pattern, seen) do
    Enum.reduce(members, pattern, fn type, acc -> refine(type, acc, seen) end)
  end

  defp refine({:Rec, _, _} = type, pattern, seen) do
    if MapSet.member?(seen, {type, pattern}) do
      if overlap?(type, pattern), do: meet(type, pattern), else: :Never
    else
      refine(unfold(type), pattern, MapSet.put(seen, {type, pattern}))
    end
  end

  defp refine(type, {:Rec, _, _} = pattern, seen) do
    if MapSet.member?(seen, {type, pattern}) do
      if overlap?(type, pattern), do: meet(type, pattern), else: :Never
    else
      refine(type, unfold(pattern), MapSet.put(seen, {type, pattern}))
    end
  end

  defp refine({:List, element}, {:List, expected}, seen),
    do: {:List, refine(element, expected, seen)}

  defp refine({:Tuple, elements}, {:Tuple, expected}, seen)
       when length(elements) == length(expected) do
    members = Enum.zip_with(elements, expected, &refine(&1, &2, seen))
    if :Never in members, do: :Never, else: {:Tuple, members}
  end

  defp refine({:Map, fields}, {:Map, expected}, seen) do
    members = Map.merge(fields, expected, fn _key, type, check -> refine(type, check, seen) end)
    if :Never in Map.values(members), do: :Never, else: {:Map, members}
  end

  # A representação estática não distingue aqui funções variádicas.
  defp refine({:Fn, _, _} = type, {:Fn, _, _}, _seen), do: type

  defp refine(type, pattern, _seen) do
    if overlap?(type, pattern), do: meet(type, pattern), else: :Never
  end

  defp refine_dynamic_members({:List, element}), do: {:List, refine(:Dynamic, element)}

  defp refine_dynamic_members({:Map, fields}),
    do: {:Map, Map.new(fields, fn {key, type} -> {key, refine(:Dynamic, type)} end)}

  defp refine_dynamic_members({:Tuple, elements}),
    do: {:Tuple, Enum.map(elements, &refine(:Dynamic, &1))}

  defp refine_dynamic_members(type), do: type

  @doc "Remove alternativas inteiramente cobertas, conservando aproximações parciais."
  def subtract(:Unknown, _pattern), do: :Unknown
  def subtract(:Dynamic, _pattern), do: :Dynamic
  def subtract(type, type), do: :Never

  def subtract({:Fn, args, _} = type, {:Fn, expected, _}),
    do: if(length(args) == length(expected), do: :Never, else: type)

  def subtract({:Rec, _, _} = type, pattern) do
    unfolded = unfold(type)
    remaining = subtract(unfolded, pattern)
    if remaining == unfolded, do: type, else: remaining
  end

  def subtract({:Union, members}, pattern), do: union(Enum.map(members, &subtract(&1, pattern)))
  def subtract(type, pattern), do: if(subtype?(type, pattern), do: :Never, else: type)

  @doc "Calcula um subtipo comum conservador."
  def meet(type, type), do: type

  def meet(left, right) do
    cond do
      subtype?(left, right) -> left
      subtype?(right, left) -> right
      primitive_disjoint?(left, right) -> :Never
      true -> {:Intersection, [left, right]}
    end
  end

  defp primitive_disjoint?(a, b),
    do: a in [:Int, :Float, :Str, :Symbol] and b in [:Int, :Float, :Str, :Symbol] and a != b

  @doc "Normaliza uma união de tipos."
  def union(types) do
    members =
      Enum.flat_map(types, &union_members/1)
      |> Enum.uniq()

    members =
      Enum.reduce(members, [], fn type, kept ->
        if Enum.any?(kept, &subtype?(type, &1)) do
          kept
        else
          Enum.reject(kept, &subtype?(&1, type)) ++ [type]
        end
      end)

    case members do
      [] -> :Never
      [type] -> type
      _ -> {:Union, members}
    end
  end

  defp union_members({:Union, members}), do: Enum.flat_map(members, &union_members/1)
  defp union_members(:Never), do: []
  defp union_members(type), do: [type]

  @doc "Verifica se dois tipos podem descrever algum mesmo valor."
  def overlap?(:Never, _), do: false
  def overlap?(_, :Never), do: false
  def overlap?(:Dynamic, _), do: true
  def overlap?(_, :Dynamic), do: true
  def overlap?(:Unknown, _), do: true
  def overlap?(_, :Unknown), do: true
  def overlap?({:infer, _}, _), do: true
  def overlap?(_, {:infer, _}), do: true
  def overlap?({:type_var, _}, _), do: true
  def overlap?(_, {:type_var, _}), do: true
  def overlap?({:Union, members}, type), do: Enum.any?(members, &overlap?(&1, type))
  def overlap?(type, {:Union, members}), do: Enum.any?(members, &overlap?(type, &1))

  def overlap?({:Intersection, requirements}, type) do
    case merge_map_requirements(requirements) do
      {:ok, fields} -> overlap?({:Map, fields}, type)
      :error -> Enum.all?(requirements, &overlap?(&1, type))
    end
  end

  def overlap?(type, {:Intersection, requirements}),
    do: overlap?({:Intersection, requirements}, type)

  def overlap?({:Tuple, left}, {:Tuple, right}) do
    length(left) == length(right) and
      Enum.zip(left, right) |> Enum.all?(fn {a, b} -> overlap?(a, b) end)
  end

  def overlap?({:Map, left}, {:Map, right}) do
    Enum.all?(left, fn {key, type} ->
      case Map.fetch(right, key) do
        {:ok, other} -> overlap?(type, other)
        :error -> true
      end
    end)
  end

  def overlap?({:List, _}, {:List, _}), do: true

  def overlap?({:Fn, left, result} = actual, {:Fn, right, expected_result} = expected) do
    length(left) == length(right) and
      (subtype?(actual, expected) or subtype?(expected, actual) or
         ((has_type_var?(actual) or has_type_var?(expected)) and
            overlap?(result, expected_result)))
  end

  def overlap?({:Map, _}, :Map), do: true
  def overlap?(:Map, {:Map, _}), do: true
  def overlap?({:List, _}, :List), do: true
  def overlap?(:List, {:List, _}), do: true
  def overlap?({:Tuple, _}, :Tuple), do: true
  def overlap?(:Tuple, {:Tuple, _}), do: true
  def overlap?({:Fn, _, _}, :Fn), do: true
  def overlap?(:Fn, {:Fn, _, _}), do: true
  def overlap?(left, right), do: subtype?(left, right) or subtype?(right, left)

  defp has_type_var?({:type_var, _}), do: true
  defp has_type_var?(type), do: any_child?(type, &has_type_var?/1)

  @doc "Verifica se uma assinatura polimórfica pode satisfazer um tipo de função concreto."
  def function_matches?(
        %{args: args, result: result} = signature,
        {:Fn, expected_args, _} = expected
      )
      when length(args) == length(expected_args) do
    bounds = Map.get(signature, :bounds, %{})

    case Enum.zip(args, expected_args)
         |> Enum.reduce_while({:ok, %{}}, fn {argument, required}, {:ok, substitutions} ->
           case match_function_input(argument, required, substitutions, bounds) do
             {:ok, next} -> {:cont, {:ok, next}}
             :error -> {:halt, :error}
           end
         end) do
      {:ok, substitutions} -> subtype?(substitute({:Fn, args, result}, substitutions), expected)
      :error -> false
    end
  end

  def function_matches?(_, _), do: false

  defp match_function_input({:type_var, name}, required, substitutions, bounds) do
    bound = Map.get(bounds, name)
    current = Map.get(substitutions, name)

    choice =
      if is_nil(current) or current == required,
        do: required,
        else: {:Union, [current, required]}

    if is_nil(bound) or subtype?(choice, bound),
      do: {:ok, Map.put(substitutions, name, choice)},
      else: :error
  end

  defp match_function_input({:List, actual}, {:List, required}, substitutions, bounds),
    do: match_function_input(actual, required, substitutions, bounds)

  defp match_function_input({:Tuple, actual}, {:Tuple, required}, substitutions, bounds)
       when length(actual) == length(required) do
    Enum.zip(actual, required)
    |> Enum.reduce_while({:ok, substitutions}, fn {left, right}, {:ok, current} ->
      case match_function_input(left, right, current, bounds) do
        {:ok, next} -> {:cont, {:ok, next}}
        :error -> {:halt, :error}
      end
    end)
  end

  defp match_function_input({:Map, actual}, {:Map, required}, substitutions, bounds) do
    Enum.reduce_while(actual, {:ok, substitutions}, fn {key, type}, {:ok, current} ->
      case Map.fetch(required, key) do
        {:ok, expected} ->
          case match_function_input(type, expected, current, bounds) do
            {:ok, next} -> {:cont, {:ok, next}}
            :error -> {:halt, :error}
          end

        :error ->
          {:halt, :error}
      end
    end)
  end

  defp match_function_input(actual, required, substitutions, _bounds) do
    if subtype?(required, actual), do: {:ok, substitutions}, else: :error
  end

  @doc "Mescla múltiplos requisitos de mapa em interseção."
  def merge_map_requirements(types) do
    Enum.reduce_while(types, {:ok, %{}}, fn
      {:Map, fields}, {:ok, merged} ->
        combined =
          Map.merge(merged, fields, fn _key, left, right -> {:Intersection, [left, right]} end)

        {:cont, {:ok, combined}}

      _, {:ok, _} ->
        {:halt, :error}
    end)
  end

  @doc """
  Substitui variáveis de tipo em uma estrutura de tipo.
  """
  def substitute({:type_var, name}, substitutions),
    do: Map.get(substitutions, name, {:type_var, name})

  def substitute(type, substitutions),
    do: map_children(type, &substitute(&1, substitutions))

  @doc "Aplica uma função aos filhos imediatos de um tipo estrutural."
  def map_children({:List, element}, fun), do: {:List, fun.(element)}

  def map_children({:Fn, arguments, result}, fun),
    do: {:Fn, Enum.map(arguments, fun), fun.(result)}

  def map_children({:Map, fields}, fun),
    do: {:Map, Map.new(fields, fn {key, type} -> {key, fun.(type)} end)}

  def map_children({tag, types}, fun) when tag in [:Tuple, :Union, :Intersection],
    do: {tag, Enum.map(types, fun)}

  def map_children({:Rec, key, body}, fun), do: {:Rec, key, fun.(body)}

  def map_children(type, _fun), do: type

  @doc "Desdobra um tipo recursivo substituindo referências a si mesmo pelo próprio Rec."
  def unfold({:Rec, key, body} = rec), do: replace_self(body, key, rec)
  def unfold(type), do: type

  defp replace_self({:Self, key}, key, rec), do: rec
  defp replace_self({:Rec, key, _} = inner, key, _rec), do: inner
  defp replace_self(type, key, rec), do: map_children(type, &replace_self(&1, key, rec))

  @doc "Aplica uma função com polaridade aos filhos imediatos de um tipo estrutural."
  def map_children_with_polarity({:Fn, arguments, result}, polarity, fun),
    do: {:Fn, Enum.map(arguments, &fun.(&1, flip_polarity(polarity))), fun.(result, polarity)}

  def map_children_with_polarity(type, polarity, fun),
    do: map_children(type, &fun.(&1, polarity))

  defp flip_polarity(:positive), do: :negative
  defp flip_polarity(:negative), do: :positive

  @doc "Acumula um valor sobre os filhos imediatos de um tipo estrutural."
  def fold_children({:List, element}, acc, fun), do: fun.(element, acc)

  def fold_children({:Fn, arguments, result}, acc, fun),
    do: Enum.reduce([result | arguments], acc, fun)

  def fold_children({:Map, fields}, acc, fun),
    do: Enum.reduce(Map.values(fields), acc, fun)

  def fold_children({tag, types}, acc, fun) when tag in [:Tuple, :Union, :Intersection],
    do: Enum.reduce(types, acc, fun)

  def fold_children({:Rec, _key, body}, acc, fun), do: fun.(body, acc)

  def fold_children(_type, acc, _fun), do: acc

  @doc false
  def any_child?(type, fun),
    do: fold_children(type, false, fn child, acc -> acc or fun.(child) end)

  @doc false
  def all_children?(type, fun),
    do: fold_children(type, true, fn child, acc -> acc and fun.(child) end)

  @doc """
  Inspeciona um valor Elixir em tempo de execução e devolve seu tipo canônico.
  """
  def of_value(val) when is_integer(val), do: :Int
  def of_value(val) when is_float(val), do: :Float
  def of_value(val) when is_binary(val), do: :Str
  def of_value(val) when is_atom(val), do: {:Symbol, val}

  def of_value(val) when is_tuple(val) do
    types = val |> :erlang.tuple_to_list() |> Enum.map(&of_value/1)
    {:Tuple, types}
  end

  def of_value(val) when is_list(val) do
    elem_types =
      val
      |> Enum.map(&of_value/1)
      |> Enum.uniq()

    case elem_types do
      [] -> {:List, :Unknown}
      [single] -> {:List, single}
      multiple -> {:List, {:Union, multiple}}
    end
  end

  def of_value(%FunctionValue{signature: %{args: args, result: result}}),
    do: {:Fn, args, result}

  def of_value(%_{} = struct) do
    fields =
      struct
      |> Map.from_struct()
      |> Map.new(fn {k, v} -> {k, of_value(v)} end)

    {:Map, fields}
  end

  def of_value(val) when is_map(val) do
    fields = Map.new(val, fn {k, v} -> {k, of_value(v)} end)
    {:Map, fields}
  end

  def of_value(val) when is_function(val) do
    {:arity, arity} = :erlang.fun_info(val, :arity)
    {:Fn, Elixir.List.duplicate(:Unknown, arity), :Unknown}
  end

  def of_value(_other), do: :Unknown
end

defimpl Inspect, for: Core.Type.FunctionValue do
  def inspect(%{signature: %{display_type: type}}, _opts),
    do: "#Função<#{Core.Type.format(type)}>"

  def inspect(%{signature: %{args: args, result: result}}, _opts) do
    "#Função<#{Core.Type.format({:Fn, args, result})}>"
  end

  def inspect(_, _opts), do: "#Função<>"
end
