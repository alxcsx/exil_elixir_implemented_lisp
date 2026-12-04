defmodule Midfield.Check.Inference.Forms.Ffi do
  @moduledoc """
  Checa formas `_ffi` e `_unsafe_ffi` em posição de expressão.
  Recebe nó FFI e ambiente; devolve nó anotado com tipo padrão `Unknown` ou erro.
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
