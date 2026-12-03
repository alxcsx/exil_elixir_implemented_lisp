defmodule Midfield.Constants.Limits do
  @moduledoc false

  @max_expansion_depth 128

  @ffi_arities 0..255

  def ffi_arities, do: @ffi_arities
  def max_expansion_depth, do: @max_expansion_depth
end
