defmodule Core.Engine do
  @moduledoc """
  Contrato do motor que executa a AST tipada, inclusive durante a expansão de macros.
  A implementação é selecionada pela configuração `:exil, :engine`.
  """

  alias Core.{AST, Env, RuntimeEnv}

  @type environment :: %Env{} | %RuntimeEnv{}
  @type artifact :: %{name: module(), binary: binary(), forms: list()}

  @callback run(ast :: term(), environment()) ::
              {:ok, term(), environment()} | {:error, String.t()}
  @callback eval(ast :: term(), environment()) :: {term(), environment()}
  @callback with_expansion_cache((-> result)) :: result when result: var
  @callback abstract(%AST.Module{}) :: list()
  @callback artifact(%AST.Module{}) :: {:ok, artifact()} | {:error, String.t()}

  @optional_callbacks abstract: 1, artifact: 1

  def impl! do
    Application.get_env(:exil, :engine) ||
      raise "nenhum motor de execução configurado; configure :exil, :engine"
  end
end
