defmodule Parser do
  @moduledoc """
  Encadeia `Parser.Lexer` e `Parser.SyntaxAnalyzer` sobre código-fonte Exil.
  Recebe string de código; devolve `{:ok, formas_ast}` ou `{:error, motivo}`.
  """

  @doc "Recebe o código-fonte em string e devolve {:ok, forms} ou {:error, motivo}."
  def parse(source) when is_binary(source) do
    with {:ok, tokens} <- Parser.Lexer.run(source) do
      Parser.SyntaxAnalyzer.run(tokens)
    end
  end
end
