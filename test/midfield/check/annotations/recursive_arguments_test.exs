defmodule Midfield.Check.Annotations.RecursiveArgumentsTest do
  use ExUnit.Case, async: true

  test "rejeita a coerção de Unknown para uma união com função em um tipo recursivo" do
    source = """
    (def-type RecFn (U :nil [(-> [Int] Int) RecFn]))
    (spec fst (-> [Int [(-> [Int] Int) RecFn]] (-> [Int] Int)))
    (def fst (_unsafe_ffi :erlang :element 2))
    (spec use-rec (-> [(U Int RecFn)] Int))
    (def use-rec
      (fn [x]
        (switch x
          (case [Int n] (+ n 1))
          (case [:nil _] 0)
          (case [[(-> [Int] Int) RecFn] pair]
            ((fst 1 pair) 10)))))
    (spec source (-> [] Unknown))
    (def source (fn [] [(fn [s] "not-an-int") :nil]))
    (use-rec (source))
    """

    assert {:error, "argumento de use-rec tem tipo Unknown" <> _} =
             Pipeline.run(source)
  end

  test "rejeita alargar o parâmetro de uma função contida em um tipo recursivo" do
    source = """
    (def-type RecFnInt (U :nil [(-> [Int] Int) RecFnInt]))
    (def-type RecFnWide (U :nil [(-> [Unknown] Int) RecFnWide]))
    (spec fst-wide (-> [Int [(-> [Unknown] Int) RecFnWide]] (-> [Unknown] Int)))
    (def fst-wide (_unsafe_ffi :erlang :element 2))
    (spec take-wide (-> [RecFnWide] Int))
    (def take-wide
      (fn [x]
        (if (is? x :nil)
          0
          (let [f (fst-wide 1 x)]
            (f "not-an-int")))))
    (spec bad (-> [Int] Int))
    (def bad (fn [n] n))
    (spec v RecFnInt)
    (def v [bad :nil])
    (take-wide v)
    """

    assert {:error, "argumento de take-wide tem tipo RecFnInt, esperado RecFnWide" <> _} =
             Pipeline.run(source)
  end
end
