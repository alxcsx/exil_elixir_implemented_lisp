defmodule Midfield.Macros.Definition do
  @moduledoc """
  **Quais parâmetros aceita?** Parâmetros fixos e um parâmetro rest opcional após a barra.

  **O que registra?** Nome, corpo, parâmetros, metadados e escopo de declaração da macro.
  """

  alias Core.AST.{Identifier, List, Tuple}
  alias Core.Env
  alias Midfield.Macros.Quote

  def expand_def_macro(
        %List{
          elements: [
            %Identifier{module: nil, name: :"def-macro"},
            %Identifier{module: nil, name: macro_name},
            %Tuple{} = params_tuple | body
          ],
          meta: meta
        } = node,
        env
      ) do
    if body == [] do
      raise "macro #{macro_name} deve ter pelo menos um corpo na linha #{meta[:line]}"
    end

    {fixed, rest} = parse_macro_params!(params_tuple, meta)

    macro_node = %{
      name: macro_name,
      args: fixed,
      rest: rest,
      body: body,
      meta: node.meta,
      scope: Map.take(env, [:current_module, :imports, :aliases])
    }

    {nil, Env.put_macro(env, macro_name, macro_node)}
  end

  def expand_def_macro(node, _env) do
    raise "sintaxe inválida para def-macro na linha #{node.meta[:line]}"
  end

  defp parse_macro_params!(%Tuple{elements: parameters}, meta) do
    {fixed, tail} = Enum.split_while(parameters, &identifier?/1)

    case tail do
      [] ->
        check_unique_params!(fixed, meta)
        {fixed, nil}

      [%Identifier{module: nil, name: :|}, %Identifier{module: nil, name: rest_name} = rest]
      when rest_name != :| ->
        check_unique_params!(fixed ++ [rest], meta)
        {fixed, rest}

      _ ->
        raise_at(
          "parâmetros devem ser identificadores, com | apenas antes do parâmetro final",
          meta
        )
    end
  end

  defp check_unique_params!(identifiers, meta) do
    names = Enum.map(identifiers, & &1.name)

    case names -- Enum.uniq(names) do
      [] ->
        :ok

      [dup | _] ->
        dup_node = Enum.find(identifiers, &(&1.name == dup))
        raise_at("declaração duplicada de #{dup}", dup_node.meta || meta)
    end
  end

  defp identifier?(%Identifier{module: nil, name: name}) when name != :|, do: true

  defp identifier?(_), do: false

  defp raise_at(message, meta) do
    case Quote.line_of(meta) do
      "?" -> raise message
      line -> raise "#{message} na linha #{line}"
    end
  end
end
