defmodule Midfield.Check.Annotations.TypeParserTest do
  use ExUnit.Case, async: true

  import Midfield.Check.TestHelpers, only: [assert_error: 2, check: 1, checked!: 1]

  alias Core.Env

  describe "união, interseção e tipos estruturais" do
    test "switch refina os ramos e aponta os tipos ausentes" do
      source = "(def x (if :true 1 \"a\")) "
      env = checked!(source <> "(def result (switch x (case [Int n] (+ n 1)) (case [Str s] s)))")
      assert %{type: {:Union, [:Int, :Str]}} = Env.get_var(env, :result)
      assert_error(source <> "(switch x (case [Int n] n))", "Str")

      assert_error(
        source <> "(switch x (case [Int n] n) (case [Str s] s)) n",
        "identificador não declarado: n"
      )
    end

    test "assert estreita nas expressões seguintes" do
      assert {:ok, _, _} =
               Pipeline.run(
                 ~S|(import Extra) (def f (fn [x] (assert (is? x Int) "quero int") (+ x 1)))|
               )
    end

    test "spec genérica infere variáveis de tipo e rejeita usos incompatíveis da mesma variável" do
      source = "(spec first (forall [T U] (-> [T U] T))) (def first (fn [a b] a))"
      env = checked!(source <> " (def n (first 1 \"x\")) (def s (first \"x\" 1))")
      assert %{type: :Int} = Env.get_var(env, :n)
      assert %{type: :Str} = Env.get_var(env, :s)

      same = "(spec same (forall T (-> [T T] T))) (def same (fn [a b] a))"
      assert_error(same <> " (same 1 \"x\")", "argumento de same")
    end

    test "união aceita cada alternativa, mas rejeita outro marcador ou tipo" do
      source =
        "(def-type Ok [:ok Int]) (def-type Failure [:error Str]) " <>
          "(def-type Result (U Ok Failure)) " <>
          "(spec accept (-> [Result] Int)) (def accept (fn [result] 1))"

      checked!(source <> " (accept [:ok 1]) (accept [:error \"bad\"])")
      assert_error(source <> " (accept [:other 1])", "argumento de accept")
      assert_error(source <> " (accept [:ok \"bad\"])", "argumento de accept")
    end

    test "interseção exige todos os campos, permite campos extras e verifica mapas aninhados" do
      source =
        "(def-type Seats {:seats Int}) (def-type Wings {:wings Float}) " <>
          "(def-type Plane (& Seats Wings)) " <>
          "(spec accept (-> [Plane] Int)) (def accept (fn [plane] 1))"

      checked!(source <> " (accept {:seats 4 :wings 2.0 :name \"A\"})")
      assert_error(source <> " (accept {:seats 4})", "argumento de accept")
      assert_error(source <> " (accept {:seats 4 :wings \"wrong\"})", "argumento de accept")

      nested =
        "(spec accept (-> [{:plane {:seats Int}}] Int)) " <>
          "(def accept (fn [item] 1))"

      checked!(nested <> " (accept {:plane {:seats 4 :wings 2.0}})")
      assert_error(nested <> " (accept {:plane {:wings 2.0}})", "argumento de accept")
    end
  end

  describe "verificação estática de subtipagem com <:" do
    test "compara tipos de mapas com largura e profundidade e reescreve para :true" do
      source = "(<: {:x {:a Int :b Int} :y {:m Int}} {:x {:a Int} :y {}})"

      assert {:ok, %Core.AST.Module{body: [%Core.AST.Literal{type: :Key, value: true}]}, _env} =
               check(source)
    end

    test "reescreve para :false quando não é subtipo" do
      source = "(<: {:x {:a Int} :y {}} {:x {:a Int :b Int} :y {:m Int}})"

      assert {:ok, %Core.AST.Module{body: [%Core.AST.Literal{type: :Key, value: false}]}, _env} =
               check(source)
    end

    test "compara tipos nomeados com def-type" do
      source =
        "(def-type Narrow {:value Str}) (def-type Wide {:value Str :other Int}) " <>
          "(<: Wide Narrow)"

      assert {:ok, %Core.AST.Module{body: [%Core.AST.Literal{type: :Key, value: true}]}, _env} =
               check(source)
    end

    test "rejeita aridade incorreta de <:" do
      assert_error("(<: Int)", "<: espera exatamente 2 argumentos")
      assert_error("(<: Int Str Unknown)", "<: espera exatamente 2 argumentos")
    end

    test "rejeita tipo não declarado em <:" do
      assert_error("(<: Invalido Int)", "tipo não declarado: Invalido")
    end

    test "tipos recursivos aceitam definições contrativas, genéricas e formatam pelo nome" do
      env =
        checked!("""
        (def-type IntList (U :nil [Int IntList]))
        (def-type Tree (U :leaf {:value Int :left Tree :right Tree}))
        (def-type RecList (forall [A] (U :nil [A (RecList A)])))
        (spec head-or-nil (-> [IntList] (U Int :nil)))
        (def head-or-nil (fn [xs] :nil))
        (spec tree-ok (-> [Tree] Tree))
        (def tree-ok (fn [t] t))
        (spec rec-ok (-> [(RecList Int)] (RecList Int)))
        (def rec-ok (fn [xs] xs))
        """)

      int_list = Env.get_type(env, :IntList)
      assert {:Rec, {:IntList, _}, _} = int_list
      assert Core.Type.format(int_list) == "IntList"
    end

    test "diagnóstico distingue argumentos inferidos de um alias recursivo" do
      source = """
      (def-type Box (forall [A] {:val A :next (U :nil (Box A))}))
      (spec make-box (forall [A] (-> [A] (Box A))))
      (def make-box (fn [x] {:val x :next :nil}))
      (spec take-int-box (-> [(Box Int)] Int))
      (def take-int-box (fn [b] 0))
      """

      assert {:ok, [0], _} = Pipeline.run(source <> "(take-int-box (make-box 42))")

      assert {:error, "argumento de take-int-box tem tipo (Box Str), esperado (Box Int)" <> _} =
               Pipeline.run(source <> ~S|(take-int-box (make-box "texto"))|)

      assert {:error, "argumento de take-int-box tem tipo (Box Unknown), esperado (Box Int)" <> _} =
               Pipeline.run(source <> "(spec d Unknown) (def d 42) (take-int-box (make-box d))")
    end

    test "is? distingue aplicações aninhadas do mesmo alias recursivo" do
      assert {:ok, [{true, false}], _} =
               Pipeline.run("""
               (def-type Box (forall [A] {:val A :next (U :nil (Box A))}))
               [(is? {:val {:val 1 :next :nil} :next :nil} (Box (Box Int)))
                (is? {:val {:val "texto" :next :nil} :next :nil} (Box (Box Int)))]
               """)
    end

    test "tipos recursivos rejeitam definições não contrativas e parâmetros genéricos diferentes" do
      assert_error("(def-type Bad Bad)", "tipo recursivo não contrativo: Bad")
      assert_error("(def-type Bad (U Bad Str))", "tipo recursivo não contrativo: Bad")
      assert_error("(def-type Bad (& Bad Str))", "tipo recursivo não contrativo: Bad")

      assert_error(
        "(def-type Bad (forall [A] (U :nil [A (Bad Int)])))",
        "referência recursiva a Bad deve usar os mesmos parâmetros"
      )
    end

    test "constraining variável de inferência contra união recursiva aceita :nil e rejeita Int" do
      assert {:ok, [%{head: 1, tail: nil}], _} =
               Pipeline.run("""
               (def-type L (U :nil {:head Int :tail L}))
               (def f (fn [x] {:head 1 :tail x}))
               (spec y L)
               (def y (f :nil))
               y
               """)

      assert_error(
        """
        (def-type L (U :nil {:head Int :tail L}))
        (def f (fn [x] {:head 1 :tail x}))
        (spec y L)
        (def y (f 5))
        """,
        "esperado L"
      )
    end
  end
end
