defmodule Core.Infer do
  @moduledoc """
  **Como modela uma variável?** Guarda limites inferiores, superiores e o nível léxico em um grafo por processo.

  **Como reutiliza um tipo inferido?** Generaliza o grafo alcançável e instancia novas variáveis nos usos.
  """
  alias Core.Type

  @key {__MODULE__, :state}

  def reset, do: Process.put(@key, %{})
  defp state, do: Process.get(@key, %{})
  defp put_state(value), do: Process.put(@key, value)

  @doc false
  def attempt(run) do
    previous = state()

    case run.() do
      :ok ->
        :ok

      error ->
        put_state(previous)
        error
    end
  end

  @doc false
  def probe(run) do
    previous = state()

    try do
      run.()
    after
      put_state(previous)
    end
  end

  def name_parameter({:infer, id}, name), do: update_node(id, &Map.put(&1, :parameter, name))
  def name_parameter(_, _), do: :ok

  def note_use({:infer, id}, line) do
    update_node(id, fn node -> Map.update(node, :lines, [line], &(&1 ++ [line])) end)
  end

  def note_use(_, _), do: :ok

  def parameter({:infer, id}) do
    case Map.fetch!(state(), id) do
      %{parameter: name} = node -> {name, Map.get(node, :lines, [])}
      _ -> nil
    end
  end

  def parameter(_), do: nil

  defp update_node(id, fun), do: put_state(Map.update!(state(), id, fun))

  def check_call({:infer, id} = variable, args, line) do
    node = Map.fetch!(state(), id)
    previous = Map.get(node, :calls, [])

    conflict =
      Enum.find(previous, fn {old, _} ->
        length(old) != length(args) or
          Enum.any?(Enum.zip(old, args), fn {a, b} -> incompatible_concrete?(a, b) end)
      end)

    case conflict do
      {old, first} ->
        name = Map.get(node, :parameter, "inferido")

        {:error,
         "chamadas incompatíveis do parâmetro #{name}: #{Type.format({:Tuple, old})} na linha #{first} e #{Type.format({:Tuple, args})} na linha #{line}"}

      nil ->
        update_node(id, &Map.put(&1, :calls, [{args, line} | previous]))
        note_use(variable, line)
        :ok
    end
  end

  defp incompatible_concrete?(a, b),
    do: a != :Never and b != :Never and concrete?(a) and concrete?(b) and not Type.overlap?(a, b)

  def fresh_generic do
    {:infer, id} = variable = fresh()
    update_node(id, &Map.put(&1, :homogeneous, true))
    variable
  end

  def unresolved_negative?({:infer, id} = var, variables, :negative) do
    var in variables and match?(%{lower: [], upper: []}, Map.fetch!(state(), id))
  end

  def unresolved_negative?({:Fn, args, ret}, variables, polarity) do
    Enum.any?(args, &unresolved_negative?(&1, variables, flip(polarity))) or
      unresolved_negative?(ret, variables, polarity)
  end

  def unresolved_negative?(type, vars, p),
    do: Type.any_child?(type, &unresolved_negative?(&1, vars, p))

  defp concrete?({:infer, _}), do: false
  defp concrete?({:type_var, _}), do: false
  defp concrete?(type), do: Type.all_children?(type, &concrete?/1)

  def fresh(level \\ 1) do
    id = System.unique_integer([:positive, :monotonic])
    put_state(Map.put(state(), id, %{lower: [], upper: [], level: level}))
    {:infer, id}
  end

  def with_rigid_bounds(bounds, check) do
    key = {__MODULE__, :rigid_bounds}
    previous = Process.put(key, bounds)

    try do
      check.()
    after
      if previous, do: Process.put(key, previous), else: Process.delete(key)
    end
  end

  def constrain(sub, super), do: constrain(sub, super, MapSet.new())

  defp constrain(t, t, _seen), do: :ok

  defp constrain(sub, super, seen) do
    pair = {sub, super}

    if MapSet.member?(seen, pair) do
      :ok
    else
      step(sub, super, MapSet.put(seen, pair))
    end
  end

  defp step({:infer, id} = var, upper, seen) do
    node = Map.fetch!(state(), id)
    upper = extrude(upper, node.level, :positive, %{})

    unless upper in node.upper do
      put_state(put_in(state(), [id, :upper], [upper | node.upper]))
    end

    each(node.lower, &constrain(&1, upper, seen), var, upper)
  end

  defp step(lower, {:infer, id} = var, seen) do
    node = Map.fetch!(state(), id)
    lower = extrude(lower, node.level, :negative, %{})

    conflict =
      Map.get(node, :homogeneous, false) and
        Enum.find(node.lower, &incompatible_concrete?(lower, &1))

    if conflict do
      {:error, {lower, conflict}}
    else
      unless lower in node.lower do
        put_state(put_in(state(), [id, :lower], [lower | node.lower]))
      end

      each(node.upper, &constrain(lower, &1, seen), lower, var)
    end
  end

  defp step({:Fn, aa, ar}, {:Fn, ba, br}, seen) when length(aa) == length(ba) do
    with :ok <- each(Enum.zip(ba, aa), fn {a, b} -> constrain(a, b, seen) end, nil, nil),
         :ok <- constrain(ar, br, seen),
         do: :ok
  end

  defp step({:List, a}, {:List, b}, seen), do: constrain(a, b, seen)

  defp step({:Tuple, a}, {:Tuple, b}, seen) when length(a) == length(b),
    do: each(Enum.zip(a, b), fn {x, y} -> constrain(x, y, seen) end, nil, nil)

  defp step({:Map, a} = actual, {:Map, b} = expected, seen) do
    each(
      b,
      fn {k, t} ->
        case Map.fetch(a, k) do
          {:ok, v} -> constrain(v, t, seen)
          :error -> {:error, {actual, expected}}
        end
      end,
      actual,
      expected
    )
  end

  defp step({:Union, members}, b, seen), do: each(members, &constrain(&1, b, seen), nil, nil)

  defp step(a, {:Intersection, members}, seen),
    do: each(members, &constrain(a, &1, seen), nil, nil)

  defp step({:Rec, _, _} = a, {:Rec, _, _} = b, seen),
    do: constrain(Type.unfold(a), Type.unfold(b), seen)

  defp step({:Rec, _, _} = a, b, seen), do: constrain(Type.unfold(a), b, seen)
  defp step(a, {:Rec, _, _} = b, seen), do: constrain(a, Type.unfold(b), seen)

  defp step({:type_var, name} = a, b, seen) do
    bound = Process.get({__MODULE__, :rigid_bounds}, %{}) |> Map.get(name)

    if bound && b != a,
      do: constrain(bound, b, seen),
      else: if(Type.subtype?(a, b), do: :ok, else: {:error, {a, b}})
  end

  defp step(a, {:Union, members}, seen) do
    if Enum.any?(members, &(attempt(fn -> constrain(a, &1, seen) end) == :ok)) do
      :ok
    else
      {:error, {a, {:Union, members}}}
    end
  end

  defp step(a, b, _seen), do: if(Type.subtype?(a, b), do: :ok, else: {:error, {a, b}})

  defp each(items, fun, _a, _b) do
    Enum.reduce_while(items, :ok, fn item, :ok ->
      case fun.(item) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  # Ao atravessar um nível, uma variável mais interna é ligada a uma cópia
  # exterior na direção determinada pela polaridade.
  defp extrude({:infer, id} = var, level, polarity, seen) do
    node = Map.fetch!(state(), id)

    cond do
      node.level <= level ->
        var

      Map.has_key?(seen, id) ->
        Map.fetch!(seen, id)

      true ->
        copy = fresh(level)
        seen = Map.put(seen, id, copy)
        bounds = if polarity == :positive, do: node.lower, else: node.upper

        Enum.each(bounds, fn b ->
          b = extrude(b, level, polarity, seen)
          if polarity == :positive, do: constrain(b, copy), else: constrain(copy, b)
        end)

        copy
    end
  end

  # Percorre o corpo finito de Rec. Self é uma referência e não tem filhos.
  defp extrude(t, level, p, seen),
    do: Type.map_children_with_polarity(t, p, &extrude(&1, level, &2, seen))

  defp flip(:positive), do: :negative
  defp flip(:negative), do: :positive

  @doc "Congela o grafo alcançável; variáveis exteriores permanecem compartilhadas."
  def generalize(type, level \\ 0) do
    ids = reachable(type, MapSet.new())
    nodes = Map.take(state(), MapSet.to_list(ids))
    %{type: type, nodes: nodes, level: level}
  end

  defp reachable({:infer, id}, seen) do
    if MapSet.member?(seen, id) do
      seen
    else
      node = Map.fetch!(state(), id)
      Enum.reduce(node.lower ++ node.upper, MapSet.put(seen, id), &reachable/2)
    end
  end

  # Os argumentos do alias fazem parte da exibição mesmo quando não aparecem no corpo.
  defp reachable({:Rec, {_, _, arguments}, body}, seen),
    do: Enum.reduce([body | arguments], seen, &reachable/2)

  defp reachable(type, seen), do: Type.fold_children(type, seen, &reachable/2)

  def instantiate(%{type: type, nodes: nodes, level: level}, target_level \\ 1) do
    mapping =
      Map.new(nodes, fn {id, n} ->
        {id, if(n.level > level, do: fresh(target_level), else: {:infer, id})}
      end)

    Enum.each(nodes, fn {id, n} ->
      case mapping[id] do
        {:infer, ^id} ->
          :ok

        {:infer, new_id} ->
          new = %{
            n
            | level: target_level,
              lower: Enum.map(n.lower, &replace(&1, mapping)),
              upper: Enum.map(n.upper, &replace(&1, mapping))
          }

          put_state(Map.put(state(), new_id, new))
      end
    end)

    replace(type, mapping)
  end

  defp replace({:infer, id} = t, map), do: Map.get(map, id, t)
  defp replace(t, map), do: Type.map_children(t, &replace(&1, map))

  @doc false
  def describe(type, polarity \\ :positive), do: coalesce(type, polarity, MapSet.new(), :display)

  @doc "Apresenta limites por polaridade, conservando variáveis sem solução."
  def coalesce(type, polarity \\ :positive),
    do: coalesce(type, polarity, MapSet.new(), :constraint)

  defp coalesce({:infer, id} = var, p, seen, mode) do
    node = Map.fetch!(state(), id)
    bounds = if p == :positive, do: node.lower, else: node.upper

    cond do
      MapSet.member?(seen, {id, p}) ->
        if mode == :display, do: {:display_cycle, var}, else: var

      bounds == [] ->
        var

      true ->
        values =
          bounds
          |> Enum.reverse()
          |> Enum.map(&coalesce(&1, p, MapSet.put(seen, {id, p}), mode))
          |> Enum.reject(&match?({:display_cycle, _}, &1))

        case values do
          [] -> var
          values when p == :positive -> Type.union(values)
          [first | rest] -> Enum.reduce(rest, first, &Type.meet/2)
        end
    end
  end

  defp coalesce(t, p, seen, mode),
    do: Type.map_children_with_polarity(t, p, &coalesce(&1, &2, seen, mode))
end
