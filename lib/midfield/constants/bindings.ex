defmodule Midfield.Constants.Bindings do
  @moduledoc """
  Fornece vínculos padrão usados quando a checagem ainda não dispõe de tipo específico.
  """

  @unknown_binding %{type: :Unknown, arity: :unknown}

  def unknown_binding, do: @unknown_binding
end
