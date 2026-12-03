defmodule Midfield.Constants.Language do
  @moduledoc false

  alias Core.Type

  @compiler_keywords [:"def-macro", :"def-module", :unquote, :"unquote-splicing", :quote]
  @removed_types [:Any, :Dynamic]
  @ffi_forms [:_ffi, :_unsafe_ffi]
  @special_forms [
                   :"<:",
                   :def,
                   :fn,
                   :let,
                   :if,
                   :_type,
                   :spec,
                   :"def-type"
                 ] ++ @ffi_forms ++ [:"Type/prev"]
  @primitive_types Type.primitive_types()
  @type_operators [:U, :&]
  @reserved_names @compiler_keywords ++ @special_forms ++ @primitive_types ++ @type_operators

  def compiler_keywords, do: @compiler_keywords
  def removed_types, do: @removed_types
  def ffi_forms, do: @ffi_forms
  def special_forms, do: @special_forms
  def primitive_types, do: @primitive_types
  def type_operators, do: @type_operators
  def reserved_names, do: @reserved_names
end
