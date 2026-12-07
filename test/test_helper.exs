if engine = System.get_env("EXIL_ENGINE") do
  Application.put_env(:exil, :engine, Module.concat([engine]))
end

formatters =
  if System.get_env("CI") do
    [JUnitFormatter]
  else
    [ExUnit.CLIFormatter]
  end

engine = Application.get_env(:exil, :engine)

codegen? =
  Code.ensure_loaded?(engine) and function_exported?(engine, :abstract, 1)

excluded = if codegen?, do: [], else: [:codegen]
ExUnit.configure(exclude: [:nice_to_have, :pending] ++ excluded)
ExUnit.start(formatters: formatters)

defmodule Midfield.Check.TestHelpers do
  import ExUnit.Assertions

  alias Core.AST
  alias Core.Env
  alias Midfield.Check.TypeChecker
  alias Midfield.Desugar.Desugar
  alias Midfield.Macros.MacroExpander

  def check(source) do
    {:ok, forms} = Parser.parse(source)

    prelude = %{Pipeline.base_env() | current_module: :__main__}
    module_env = Env.new(prelude)

    with {:ok, expanded, env} <-
           MacroExpander.run(%AST.Module{name: :__main__, body: forms}, module_env),
         {:ok, desugared} <- Desugar.run(expanded) do
      TypeChecker.run(desugared, env)
    end
  end

  def checked!(source) do
    assert {:ok, %AST.Module{}, env} = check(source)
    env
  end

  def assert_error(source, expected) do
    assert {:error, message} = check(source)
    assert message =~ expected
    message
  end
end

defmodule Midfield.Macros.TestHelpers do
  alias Core.AST

  def id(name), do: %AST.Identifier{name: name}
  def int(val), do: %AST.Literal{type: :Int, value: val}
  def lst(elems), do: %AST.List{elements: elems}
  def tup(elems), do: %AST.Tuple{elements: elems}
  def map_node(pairs), do: %AST.Map{pairs: pairs}
end
