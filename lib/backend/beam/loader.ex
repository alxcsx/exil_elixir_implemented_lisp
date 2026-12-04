defmodule Backend.Beam.Loader do
  @moduledoc """
  Carrega binários BEAM em memória na VM via `:code.load_binary/3`.
  Recebe nome do módulo e bytecode; devolve `:ok` ou `{:error, motivo}`.
  """

  def load_bytecode(mod_name, bytecode) do
    case :code.load_binary(mod_name, ~c"nofile", bytecode) do
      {:module, ^mod_name} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end
end
