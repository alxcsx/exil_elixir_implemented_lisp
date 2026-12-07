defmodule Midfield.Diagnostics.Diagnostic do
  @moduledoc """
  Formata mensagens de erro com arquivo, linha e contexto de expansão ou corpo de macro.
  Recebe mensagem e metadados ou ambiente; devolve `{:error, texto}`.
  """

  def with_file(message, %{file: nil}), do: message

  def with_file(message, %{file: file}), do: "#{file}: #{message}"

  def error(message, meta) when is_map(meta),
    do:
      {:error,
       "#{message} na linha #{Map.get(meta, :line, "?")}" <>
         if(meta[:macro], do: " (na expansão de #{meta[:macro]})", else: "")}

  def error(message, _meta), do: {:error, message}
end
