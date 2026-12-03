defmodule Midfield.Check.Declarations.DefinitionTest do
  use ExUnit.Case, async: true

  import Midfield.Check.TestHelpers, only: [assert_error: 2, check: 1]

  describe "ordem e visibilidade das declarações" do
    test "sombreamento posicional com Type/prev e prev em def, def-type e spec" do
      assert {:ok, [3], _} =
               Pipeline.run("""
               (def x 1)
               (def x (+ (Type/prev x) 2))
               x
               """)

      assert {:ok, [10], _} =
               Pipeline.run("""
               (def f (fn [n] (+ n 1)))
               (def f (fn [n] (+ ((prev f) n) 5)))
               (f 4)
               """)

      assert {:ok, [%{value: 42}], _} =
               Pipeline.run("""
               (def-type Box Int)
               (def-type Box {:value (Type/prev Box)})
               (spec id-box (-> [Box] Box))
               (def id-box (fn [b] b))
               (id-box {:value 42})
               """)

      assert_error("(def x (+ (Type/prev x) 1))", "sem definição anterior para x")
      assert_error("(def-type A (Type/prev A))", "sem definição anterior para A")
    end

    test "prev pode ser sombreado por vínculos do usuário enquanto Type/prev sempre funciona" do
      assert {:ok, [11], _} =
               Pipeline.run("""
               (def x 10)
               (def x (let [prev (fn [n] (+ n 1))] (prev (Type/prev x))))
               x
               """)
    end

    test "referências adiantadas usam a spec vigente no primeiro def posterior" do
      assert {:ok, _module, _env} =
               check("""
               (spec call-g (-> [Int] Int))
               (def call-g (fn [n] (g n)))
               (spec g (-> [Int] Int))
               (def g (fn [n] (+ n 1)))
               (spec g (-> [Str] Str))
               (def g (fn [s] s))
               """)

      assert_error(
        """
        (spec call-g (-> [Str] Str))
        (def call-g (fn [s] (g s)))
        (spec g (-> [Int] Int))
        (def g (fn [n] (+ n 1)))
        (spec g (-> [Str] Str))
        (def g (fn [s] s))
        """,
        "argumento de g tem tipo Str, esperado Int"
      )
    end

    test "def com :nil, formatação de :nil e inferência em spec de mapa" do
      assert {:ok, [nil], _} = Pipeline.run("(def x :nil) x")
      assert Core.Type.format({:Symbol, nil}) == ":nil"

      assert {:ok, [%{t: 1}], _} =
               Pipeline.run("(def f (fn [x] {:t x})) (spec y {:t Int}) (def y (f 1)) y")
    end
  end
end
