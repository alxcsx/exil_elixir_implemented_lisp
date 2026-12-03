defmodule Midfield.Diagnostics.Diagnostic do
  @moduledoc """
  **O que recebe?** Uma mensagem e os metadados do nó, ou um ambiente com o caminho do arquivo.

  **O que devolve?** `error/2` produz a tupla de erro. `with_file/2` acrescenta o caminho à mensagem.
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
