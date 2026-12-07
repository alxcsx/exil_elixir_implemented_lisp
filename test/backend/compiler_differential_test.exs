Code.require_file("reference_helper.exs", __DIR__)

defmodule Backend.CompilerDifferentialTest do
  use ExUnit.Case, async: true

  @moduletag :codegen

  alias Backend.ReferenceCases

  for path <- ReferenceCases.paths() do
    @tag timeout: 60_000
    test "BEAM matches the reference observation for #{path}" do
      path = unquote(path)
      assert ReferenceCases.observe(path) == ReferenceCases.expected(path)
    end
  end
end
