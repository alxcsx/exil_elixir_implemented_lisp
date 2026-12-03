defmodule Midfield.Check.TypeCheckerTest do
  use ExUnit.Case, async: true

  import Midfield.Check.TestHelpers, only: [check: 1]

  describe "integração da checagem" do
    test "função variádica chamada com aridade exata (zero argumentos no rest)" do
      source = """
      (def f (fn [a | rest] a))
      (f 42)
      """

      assert {:ok, _module, _env} = check(source)
    end
  end
end
