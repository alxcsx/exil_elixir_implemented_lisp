defmodule Midfield.Check.Inference.Forms.Ffi do
  @moduledoc false

  alias Core.AST.{Identifier, List}
  alias Midfield.Check.Inference.Bindings.Binding

  def check_ffi(%List{elements: [%Identifier{name: name} | _]} = node, env) do
    case Binding.ffi_target(node) do
      {:ok, _module, _function, _arity} -> {:ok, node, env}
      :error -> Binding.invalid_ffi(Binding.public_ffi_name(name), node.meta)
    end
  end
end
