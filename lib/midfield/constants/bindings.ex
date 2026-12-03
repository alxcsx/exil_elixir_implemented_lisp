defmodule Midfield.Constants.Bindings do
  @moduledoc false

  @unknown_binding %{type: :Unknown, arity: :unknown}

  def unknown_binding, do: @unknown_binding
end
