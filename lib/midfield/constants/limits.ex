defmodule Midfield.Constants.Limits do
  @moduledoc """
  **Quais limites ficam aqui?** A profundidade máxima de expansão de macro e as aridades admitidas na declaração FFI.

  **Quem os aplica?** O expansor de macros e as etapas de checagem e emissão de FFI.
  """

  @max_expansion_depth 128

  @ffi_arities 0..255

  def ffi_arities, do: @ffi_arities
  def max_expansion_depth, do: @max_expansion_depth
end
