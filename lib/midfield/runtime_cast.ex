defmodule Midfield.RuntimeCast do
  @moduledoc false

  alias Core.AST
  alias Core.AST.{Identifier, List, Literal, Tuple}

  # A árvore gerada contém apenas let, if, fn e chamadas comuns.
  def lower(expression, source, target) do
    line = Map.get(expression.meta, :line, "?")
    narrowed = narrow(expression, source, target, line)
    %{narrowed | meta: Map.put(expression.meta, :result_type, target)}
  end

  defp narrow(expression, _, target, _) when target in [:Unknown, :Dynamic], do: expression

  defp narrow(expression, source, target, line) do
    variable = temporary()

    body =
      if match?({:Union, _}, target) do
        {:Union, arms} = target

        arms
        |> Enum.sort_by(&(&1 == :Dynamic))
        |> Enum.reverse()
        |> Enum.reduce(fail(variable, target, line), fn arm, fallback ->
          branch(test(variable, arm), rebuild(variable, source, arm, line), fallback)
        end)
      else
        branch(
          test(variable, target),
          rebuild(variable, source, target, line),
          fail(variable, target, line)
        )
      end

    form([id(:let), %Tuple{elements: [variable, expression]}, body])
  end

  defp rebuild(value, source, {:Fn, args, result}, line) do
    params = Enum.map(args, fn _ -> temporary() end)
    converted = Enum.zip_with(params, args, &narrow(&1, :Dynamic, &2, line))

    invocation =
      native(Backend.Runtime, :invoke_narrowed, [
        value,
        tuple(converted),
        type(source),
        literal(line)
      ])

    generated_fn(params, args, result, narrow(invocation, :Dynamic, result, line))
  end

  defp rebuild(value, source, {:Intersection, members} = target, line),
    do: rebuild_intersection(value, source, members, target, line)

  defp rebuild(value, source, {:List, element}, line) do
    original =
      case source do
        {:List, type} -> type
        _ -> :Dynamic
      end

    param = temporary()
    callback = generated_fn([param], [:Dynamic], element, narrow(param, original, element, line))
    native(Backend.Runtime, :map_narrowed, [value, callback])
  end

  defp rebuild(value, source, {:Tuple, types}, line) do
    original =
      case source do
        {:Tuple, items} when length(items) == length(types) -> items
        _ -> Elixir.List.duplicate(:Dynamic, length(types))
      end

    items =
      Enum.zip(types, original)
      |> Enum.with_index(1)
      |> Enum.map(fn {{type, from}, index} ->
        narrow(native(:erlang, :element, [literal(index), value]), from, type, line)
      end)

    tuple(items)
  end

  defp rebuild(value, source, {:Map, fields}, line),
    do: rebuild_map(value, source, fields, line)

  defp rebuild(value, _, _, _), do: value

  defp rebuild_intersection(value, source, members, target, line) do
    if Enum.all?(members, &match?({:Fn, _, _}, &1)) do
      {:Fn, args, _} = hd(members)
      params = Enum.map(args, fn _ -> temporary() end)

      body =
        members
        |> Enum.reverse()
        |> Enum.reduce(fail(tuple(params), target, line), fn {:Fn, args, _} = member, fallback ->
          accepts = Enum.zip_with(params, args, &test/2)

          check =
            Enum.reduce(Enum.reverse(accepts), literal(true), &branch(&1, &2, literal(false)))

          branch(check, form([rebuild(value, source, member, line) | params]), fallback)
        end)

      generated_fn(params, Elixir.List.duplicate(:Unknown, length(args)), :Unknown, body)
    else
      Enum.reduce(members, value, &narrow(&2, source, &1, line))
    end
  end

  defp rebuild_map(value, source, fields, line) do
    original =
      case source do
        {:Map, types} -> types
        _ -> %{}
      end

    pairs =
      Enum.map(fields, fn {key, expected} ->
        field = literal(key)

        converted =
          narrow(
            native(:maps, :get, [field, value]),
            Map.get(original, key, :Dynamic),
            expected,
            line
          )

        {field, converted}
      end)

    native(:maps, :merge, [value, %AST.Map{pairs: pairs}])
  end

  defp generated_fn(params, args, result, body) do
    %List{
      elements: [id(:fn), tuple(params), body],
      meta: %{inferred_signature: %{args: args, result: result}}
    }
  end

  defp test(value, target), do: form([id(:"Prelude/matches-type?"), value, type(target)])

  defp fail(value, target, line) do
    message =
      native(Backend.Runtime, :conversion_message, [value, type(target), literal(line)])

    form([id(:"Prelude/panic"), message])
  end

  defp branch(test, yes, no), do: form([id(:if), test, yes, no])

  defp native(module, function, args),
    do:
      form([
        form([id(:_unsafe_ffi), literal(module), literal(function), literal(length(args))]) | args
      ])

  defp form(elements), do: %List{elements: elements}
  defp tuple(elements), do: %Tuple{elements: elements}
  defp type(value), do: %Literal{type: :Type, value: value}
  defp literal(value) when is_integer(value), do: AST.int(value)
  defp literal(value) when is_binary(value), do: AST.str(value)
  defp literal(value), do: AST.key(value)
  defp id(name), do: %Identifier{name: name}
  defp temporary, do: id(make_ref())
end
