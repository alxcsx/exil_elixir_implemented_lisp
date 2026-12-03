defmodule Backend.Beam.Loader do
  @moduledoc """
  **O que entra?** O nome do módulo e o binário BEAM.

  **O que sai?** `:ok` após o carregamento, ou `{:error, reason}` se a VM recusar o binário.
  """

  def load_bytecode(mod_name, bytecode) do
    case :code.load_binary(mod_name, ~c"nofile", bytecode) do
      {:module, ^mod_name} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end
end
