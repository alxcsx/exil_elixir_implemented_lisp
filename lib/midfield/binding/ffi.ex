defmodule Midfield.Binding.FFI do
  @moduledoc false

  import Midfield.Diagnostic, only: [error: 2]

  alias Core.AST
  alias Core.AST.{Identifier, List}

  def ffi_binding(node) do
    case ffi_target(node) do
      {:ok, _, _, arity} ->
        %{type: {:Fn, Elixir.List.duplicate(:Unknown, arity), :Unknown}, arity: arity}

      :error ->
        %{type: :Unknown, arity: :unknown}
    end
  end

  def ffi_target(%List{
        elements: [
          %Identifier{name: name},
          %AST.Literal{type: :Key, value: mod},
          %AST.Literal{type: :Key, value: fun},
          %AST.Literal{type: :Int, value: arity}
        ]
      })
      when name in [:_ffi, :_unsafe_ffi] and is_atom(mod) and is_atom(fun) and arity in 0..255,
      do: {:ok, mod, fun, arity}

  def ffi_target(_), do: :error

  def public_ffi_name(name), do: name

  def invalid_ffi(name, meta),
    do:
      error(
        "forma #{name} inválida: esperado módulo, função e aridade não negativa",
        meta
      )

  def annotate_ffi_binding(binding, value) do
    case ffi_target(value) do
      {:ok, Core.AST, function, 1} ->
        literal_type = Map.get(%{int: :Int, float: :Float, str: :Str, key: :Symbol}, function)

        case {binding.type, binding[:signature], literal_type} do
          {{:Fn, args, _}, %{} = signature, type} when not is_nil(type) ->
            result = {:AstLiteral, type}
            %{binding | type: {:Fn, args, result}, signature: %{signature | result: result}}

          _ ->
            binding
        end

      {:ok, module, _, _} when module not in [Core.AST, Midfield.TypeCase] ->
        case value do
          %List{elements: [%Identifier{name: :_ffi} | _]} ->
            Map.put(binding, :ffi_unwrap, true)

          _ ->
            binding
        end

      _ ->
        binding
    end
  end

  def unwrap_ffi_argument({:AstLiteral, type}, true), do: type
  def unwrap_ffi_argument(type, _), do: type
end
