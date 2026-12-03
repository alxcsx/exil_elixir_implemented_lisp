defmodule Midfield.Constants.Language do
  @moduledoc """
  **Quais nomes reúne?** Palavras do compilador, formas especiais, tipos primitivos e operadores de tipo.

  **Como se forma a lista reservada?** Ela combina esses grupos para a validação de declarações.
  """

  alias Core.Type

  @compiler_keywords [:"def-macro", :"def-module", :unquote, :"unquote-splicing", :quote]
  @ffi_forms [:_ffi, :_unsafe_ffi]
  @special_forms [
                   :"<:",
                   :def,
                   :fn,
                   :let,
                   :if,
                   :"type-of",
                   :as,
                   :spec,
                   :"def-type"
                 ] ++ @ffi_forms
  @primitive_types Type.primitive_types()
  @type_operators [:U, :&]
  @reserved_names @compiler_keywords ++ @special_forms ++ @primitive_types ++ @type_operators

  def compiler_keywords, do: @compiler_keywords
  def ffi_forms, do: @ffi_forms
  def special_forms, do: @special_forms
  def primitive_types, do: @primitive_types
  def type_operators, do: @type_operators
  def reserved_names, do: @reserved_names
end
