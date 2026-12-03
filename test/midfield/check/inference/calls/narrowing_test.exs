defmodule Midfield.Check.Inference.Calls.NarrowingTest do
  use ExUnit.Case, async: true

  import Midfield.Check.TestHelpers, only: [assert_error: 2, checked!: 1]

  describe "testes de tipos e exaustividade" do
    test "estreita os dois ramos e permite absurd após cobrir a união" do
      checked!(~S|(spec f (-> [(U Int Str)] Int))
      (def f (fn [x] (if (is? x Int) (+ x 1) (if (is? x Str) 0 (absurd x)))))|)

      assert_error(
        ~S|(spec f (-> [(U Int Str)] Int)) (def f (fn [x] (if (is? x Int) 1 (absurd x))))|,
        "Str"
      )

      assert_error(
        ~S|(spec f (-> [Unknown] Int)) (def f (fn [x] (if (is? x Int) 1 (absurd x))))|,
        "Unknown"
      )
    end

    test "respeita sombreamento e rejeita tipos não testáveis" do
      checked!(
        ~S|(spec f (-> [(U Int Str)] Int)) (def f (fn [x] (if (is? x Int) (let [x "texto"] 1) 0)))|
      )

      assert_error("(is? 1 Unknown)", "não testável")
      assert_error("(is? 1 (List Unknown))", "não testável")
      assert_error("(panic 1)", "argumento de panic tem tipo Int, esperado Str")
    end

    test "função testada por aridade não ganha argumentos arbitrários" do
      checked!(~S|(spec f (-> [Unknown] Int)) (def f (fn [x] (if (is? x (-> [Int] Str)) 1 0)))|)

      assert_error(
        ~S|(spec f (-> [Unknown] Unknown)) (def f (fn [x] (if (is? x (-> [Int] Str)) (x 1) 0)))|,
        "esperado Never"
      )
    end
  end

  describe "predicados sobre uniões e tipos recursivos" do
    test "is? e switch aceitam união de tipos testáveis e rejeitam se algum membro não for testável" do
      assert {:ok, [{1, "a"}], _} =
               Pipeline.run("""
               (spec f (-> [(U Int Str Bool)] (U Int Str)))
               (def f (fn [x] (if (is? x (U Int Str)) x "a")))
               [(f 1) (f :true)]
               """)

      assert_error(
        """
        (spec f (-> [Unknown] Int))
        (def f (fn [x] (if (is? x (U Int Unknown)) 1 0)))
        """,
        "tipo não testável"
      )
    end

    test "switch e runtime_test? funcionam sobre IntList recursiva" do
      assert {:ok, [6], _} =
               Pipeline.run("""
               (def-type IntList (U :nil [Int IntList]))
               (spec fst (-> [Int [Int IntList]] Int))
               (def fst (_unsafe_ffi :erlang :element 2))
               (spec snd (-> [Int [Int IntList]] IntList))
               (def snd (_unsafe_ffi :erlang :element 2))
               (spec sum-list (-> [IntList] Int))
               (def sum-list
                 (fn [xs]
                   (switch xs
                     (case :nil _ 0)
                     (case [Int IntList] pair
                       (+ (fst 1 pair) (sum-list (snd 2 pair)))))))
               (sum-list [1 [2 [3 :nil]]])
               """)

      assert {:ok, [false], _} =
               Pipeline.run("""
               (def-type IntList (U :nil [Int IntList]))
               (spec check-list (-> [Unknown] Bool))
               (def check-list (fn [x] (is? x IntList)))
               (check-list [1 ["bad" :nil]])
               """)
    end
  end

  test "Unknown exige estreitamento antes de uma operação concreta" do
    assert {:error, message} =
             Pipeline.run("(spec x Unknown) (def x 4) (/ x 2)")

    assert message =~ "tem tipo Unknown, esperado Int"

    assert {:ok, [{true, 2}], _} =
             Pipeline.run("""
             (spec x Unknown)
             (def x 4)
             [(== x 4) (if (is? x Int) (/ x 2) 0)]
             """)
  end

  test "is? testa tipos compostos e distingue nós da AST de valores literais" do
    assert {:ok, results, _} =
             Pipeline.run("""
             (import Ast as ast)
             (import List)
             [(is? (list 1 2) (List Int))
              (is? [1 "a"] [Int Str])
              (is? {:v :ok} {:v :ok})
              (is? (fn [x] x) (-> [Int] Str))
              (is? (ast/int 3) Int)]
             """)

    assert {true, true, true, true, false} = List.last(results)

    assert {:error, message} =
             Pipeline.run("(spec fingir (-> [Unknown Unknown] (Narrows 0 1)))")

    assert message =~ "assinatura de predicado inválida ou fora do Prelude"
  end
end
