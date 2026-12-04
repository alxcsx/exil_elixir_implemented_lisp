defmodule Midfield.Check.DefinitionReadinessTest do
  use ExUnit.Case, async: true

  @definitions """
  (spec first (-> [] Int))
  (spec last (-> [] Int))
  (def first (fn [] (last)))
  """

  @last "(def last (fn [] 42))\n"

  test "the typed inspector rejects an early top-level call without executing it" do
    source = @definitions <> "(first)\n" <> @last

    assert {:error, "first depende de last, que ainda não foi definido, na linha 4"} =
             Pipeline.expand(source, expansion: :typed)
  end

  test "definition initializers check transitive dependencies" do
    source =
      @definitions <>
        """
        (def relay (fn [] (first)))
        (def result (relay))
        """ <> @last

    assert {:error, "relay depende de last, que ainda não foi definido, na linha 5"} =
             Pipeline.run(source)
  end

  test "passing a function as a value cannot escape the initialization check" do
    source =
      @definitions <>
        """
        (def invoke (fn [f] (f)))
        (invoke first)
        """ <> @last

    assert {:error, "first depende de last, que ainda não foi definido, na linha 5"} =
             Pipeline.run(source)
  end

  test "macros check dependencies before evaluating the body" do
    macro_definition = """
    (def relay (fn [] (first)))
    (def invoke (fn [f] (f)))
    (def-macro probe [] (invoke relay))
    """

    assert {:error, message} =
             Pipeline.run(@definitions <> macro_definition <> "(probe)\n" <> @last)

    assert message =~ "relay depende de last, que ainda não foi definido, na linha 6"
    assert message =~ "na linha 7 (na expansão de probe)"

    assert {:ok, [42], _} = Pipeline.run(@definitions <> macro_definition <> @last <> "(probe)")
  end

  test "mutually recursive functions are ready after both definitions" do
    prefix = """
    (spec even? (-> [Int] Bool))
    (spec odd? (-> [Int] Bool))
    (def even? (fn [n] (if (== n 0) :true (odd? (- n 1)))))
    """

    counterpart = "(def odd? (fn [n] (if (== n 0) :false (even? (- n 1)))))\n"

    assert {:error, "even? depende de odd?, que ainda não foi definido, na linha 4"} =
             Pipeline.run(prefix <> "(even? 2)\n" <> counterpart)

    assert {:ok, [true], _} = Pipeline.run(prefix <> counterpart <> "(even? 2)")
  end
end
