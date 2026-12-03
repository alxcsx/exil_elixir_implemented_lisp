defmodule Parser do
  @moduledoc """
  **O que entra?** Uma string com código Exil.

  **O que sai?** Formas da AST com informação de linha, ou um erro de análise.
  """

  @doc "Recebe o código-fonte em string e devolve {:ok, forms} ou {:error, motivo}."
  def parse(source) when is_binary(source) do
    with {:ok, tokens} <- Parser.Lexer.run(source) do
      Parser.SyntaxAnalyzer.run(tokens)
    end
  end
end
