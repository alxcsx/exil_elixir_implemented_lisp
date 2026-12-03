defmodule Midfield.Check.Inference.Forms.Ffi do
  @moduledoc """
  **O que recebe?** Uma forma `_ffi` ou `_unsafe_ffi` com módulo, função e aridade.

  **O que devolve?** O nó válido, ou um diagnóstico de alvo externo inválido.
  """

  alias Core.AST.{Identifier, List}
  alias Midfield.Check.Inference.Bindings.Ffi

  def check_ffi(%List{elements: [%Identifier{module: nil, name: name} | _]} = node, env) do
    case Ffi.ffi_target(node) do
      {:ok, _module, _function, _arity} -> {:ok, node, env}
      :error -> Ffi.invalid_ffi(name, node.meta)
    end
  end
end
