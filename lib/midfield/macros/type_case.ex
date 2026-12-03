defmodule Midfield.Macros.TypeCase do
  @moduledoc """
  **Como garante uma avaliação do sujeito?** Guarda o valor em um vínculo temporário usado pelos testes de todos os ramos.

  **O que acontece sem `else`?** A expansão termina em uma chamada marcada a `absurd` para exigir exaustividade.
  """

  alias Core.AST
  alias Core.AST.{Identifier, List, Tuple}

  def expand(value, %List{elements: branches}) do
    value = Core.AST.to_ast(value)
    meta = value.meta

    temporary = %Identifier{
      name: String.to_atom("#type-case #{System.unique_integer([:positive, :monotonic])}"),
      meta: meta
    }

    id = fn name -> %Identifier{name: name, meta: meta} end
    form = fn elements -> %List{elements: elements, meta: meta} end

    {cases, fallback, exhaustive?} =
      case Enum.reverse(branches) do
        [%List{elements: [%Identifier{module: nil, name: :else} | body]} | rest]
        when body != [] ->
          {rest, form.([id.(:let), %Tuple{elements: [], meta: meta} | body]), false}

        reversed ->
          fallback = form.([AST.identifier({:Prelude, :absurd}, meta), temporary])
          {reversed, %{fallback | meta: Map.put(meta, :exhaustiveness_check, true)}, true}
      end

    body =
      Enum.reduce(cases, fallback, fn
        %List{
          elements: [
            %Identifier{module: nil, name: :case},
            type,
            %Identifier{module: nil} = name | body
          ]
        },
        rest
        when body != [] ->
          condition = form.([id.(:is?), temporary, type])
          binding = %Tuple{elements: [name, temporary], meta: meta}
          form.([id.(:if), condition, form.([id.(:let), binding | body]), rest])

        _, _ ->
          raise "ramo de type-case exige case, tipo, nome e corpo"
      end)

    expanded = form.([id.(:let), %Tuple{elements: [temporary, value], meta: meta}, body])

    if exhaustive? do
      patterns = Enum.map(Enum.reverse(cases), fn %List{elements: [_, type | _]} -> type end)
      %{expanded | meta: Map.put(expanded.meta, :exhaustive_patterns, {temporary.name, patterns})}
    else
      expanded
    end
  end
end
