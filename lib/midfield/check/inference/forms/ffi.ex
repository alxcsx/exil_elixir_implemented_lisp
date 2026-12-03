defmodule Midfield.Check.Inference.Forms.Ffi do
  @moduledoc false

  alias Core.AST.{Identifier, List}
  alias Midfield.Check.Inference.Bindings.Ffi

  def check_ffi(%List{elements: [%Identifier{module: nil, name: name} | _]} = node, env) do
    case Ffi.ffi_target(node) do
      {:ok, _module, _function, _arity} -> {:ok, node, env}
      :error -> Ffi.invalid_ffi(name, node.meta)
    end
  end
end
