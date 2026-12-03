defmodule Midfield.Check.Gradual.RecursiveCastTest do
  use ExUnit.Case, async: true

  import Midfield.Check.TestHelpers, only: [assert_error: 2]

  describe "conversões graduais de tipos recursivos" do
    test "cast gradual de Dynamic para tipo recursivo sem função funciona em execução e falha para tipo com ->" do
      assert {:ok, [42], _} =
               Pipeline.run("""
               (def-type IntList (U :nil [Int IntList]))
               (spec fst (-> [Int [Int IntList]] Int))
               (def fst (_unsafe_ffi :erlang :element 2))
               (spec take-list (-> [IntList] Int))
               (def take-list
                 (fn [xs]
                   (type-case xs
                     (case :nil _ 0)
                     (case [Int IntList] pair (fst 1 pair)))))
               (spec dyn (-> [] Dynamic))
               (def dyn (fn [] [42 :nil]))
               (take-list (dyn))
               """)

      assert {:error, _} =
               Pipeline.run("""
               (def-type IntList (U :nil [Int IntList]))
               (spec take-list (-> [IntList] Int))
               (def take-list (fn [xs] 0))
               (spec dyn (-> [] Dynamic))
               (def dyn (fn [] [1 ["bad" :nil]]))
               (take-list (dyn))
               """)

      assert_error(
        """
        (def-type RecFn (U :nil [(-> [Int] Int) RecFn]))
        (spec take-fn (-> [RecFn] Int))
        (def take-fn (fn [x] 0))
        (spec d Dynamic)
        (def d :nil)
        (take-fn d)
        """,
        "esperado RecFn"
      )
    end
  end
end
