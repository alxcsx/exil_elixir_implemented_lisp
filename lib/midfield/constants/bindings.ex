defmodule Midfield.Constants.Bindings do
  @moduledoc """
  **Quando é usado?** Quando a checagem ainda não dispõe de um vínculo mais preciso.

  **O que devolve?** Um mapa com tipo `Unknown` e aridade `:unknown`.
  """

  @unknown_binding %{type: :Unknown, arity: :unknown}

  def unknown_binding, do: @unknown_binding
end
