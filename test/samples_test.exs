defmodule SamplesTest do
  use ExUnit.Case, async: true

  test "FFI boundary example passes type checking before failing at runtime" do
    source = File.read!("samples/errors/ffi_boundary.exl")
    assert {:ok, forms} = Parser.parse(source)
    env = %{Pipeline.base_env() | current_module: :__main__}
    module = %Core.AST.Module{name: :__main__, body: forms}
    assert {:ok, expanded, env} = Midfield.Macros.MacroExpander.run(module, Core.Env.new(env))
    assert {:ok, desugared} = Midfield.Desugar.Desugar.run(expanded)
    assert {:ok, _, _} = Midfield.Check.TypeChecker.run(desugared, env)
    assert {:error, message} = Pipeline.run(source)
    assert message =~ "erro de fronteira em size: esperado Str, recebido 3"
  end
end
