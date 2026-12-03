defmodule Midfield.Check.Inference.Calls.NarrowingInferenceTest do
  use ExUnit.Case, async: true

  alias Core.Type

  test "ramos inalcançáveis não contribuem para o retorno ou para as restrições inferidas" do
    source = """
    (spec describe (& (-> [Int] Int) (-> [Str] Str)))
    (def describe (fn [x] (if (is? x Int) (+ x 1) "texto")))
    [(describe 42) (describe "oi")]
    """

    assert {:ok, [{43, "texto"}], _} = Pipeline.run(source)

    assert {:error, message} = Pipeline.run(String.replace(source, ~s("texto"), "0"))
    assert message =~ "esperado Str"

    assert {:error, message} = Pipeline.run(String.replace(source, ~s("texto"), "missing"))
    assert message =~ "identificador não declarado: missing"

    assert {:ok, [{"texto", "texto"}], _} =
             Pipeline.run("""
             (def choose (fn [x y] (if (is? x Int) (if (is? x Str) (absurd y) y) y)))
             [(choose 42 "texto") (choose :other "texto")]
             """)
  end

  test "narrowing an open inference variable cannot hide an invalid call or result" do
    assert {:error, "valor do tipo Int não pode ser chamado" <> _} =
             Pipeline.run("(def bad (fn [x] (if (is? x Int) (x 1) 0))) (bad 42)")

    assert {:error, "argumento de size tem tipo (U Int Str), esperado Str" <> _} =
             Pipeline.run("""
             (def bad (fn [x] (if (is? x Int) x "zero")))
             (spec size (-> [Str] Int))
             (def size (_ffi :Elixir.String :length 1))
             (size (bad 5))
             """)
  end

  test "estreitamentos sucessivos preservam a interseção de tipos recursivos" do
    assert {:error, message} =
             Pipeline.run("""
             (def-type A (U :nil {:head (U Int Str) :tail A}))
             (def-type B (U :nil {:head (U Int Float) :tail B}))
             (spec visit (-> [A] Int))
             (def visit (fn [x]
               (if (is? x B)
                 (if (is? x {:head Int :tail {:head Int :tail :nil}}) "texto" 1)
                 0)))
             """)

    assert message =~ "esperado Int"
  end

  test "narrowing retains information in structural types and in the false branch" do
    open = {:infer, 1}
    tuple = {:Tuple, [open]}
    map = {:Map, %{key: {:List, open}}}
    assert Type.overlap?(open, :Int)
    assert Type.refine({:Union, [tuple, :Str]}, {:Tuple, [:Int]}) == {:Tuple, [:Int]}
    assert Type.refine(map, {:Map, %{key: {:List, :Int}}}) == {:Map, %{key: {:List, :Int}}}
    assert Type.subtract(map, {:Map, %{key: {:List, :Int}}}) == map

    assert {:ok, results, _} =
             Pipeline.run("""
             (import Extra)
             (def check (fn [x] (if (is? x Int) (+ x 1) x)))
             (def increment (fn [x] (assert (is? x Int) "esperava Int") (+ x 1)))
             [(increment 2) (check "text")]
             """)

    assert {3, "text"} = List.last(results)
  end

  test "exhaustive switch infers the union of the input cases" do
    source = "(def visit (fn [x] (switch x (case [Int n] n) (case [Str s] 0))))"
    assert {:ok, [{3, 0}], _} = Pipeline.run(source <> ~S| [(visit 3) (visit "text")]|)
    assert {:error, message} = Pipeline.run(source <> " (visit :ok)")
    assert message =~ "esperado (U Int Str)"
    assert {:ok, [value], _} = Pipeline.run(source)
    assert inspect(value) == "#Função<(-> [(U Int Str)] Int)>"
  end

  test "annotated functions can refer to each other and to their lexical module" do
    assert {:ok, [true], _} =
             Pipeline.run("""
             (spec even? (-> [Int] Bool))
             (def even? (fn [n] (if (== n 0) :true (odd? (- n 1)))))
             (def base :false)
             (spec odd? (-> [Int] Bool))
             (def odd? (fn [n] (if (== n 0) base (even? (- n 1)))))
             (even? 4)
             """)

    assert {:error, message} =
             Pipeline.run("(spec f (-> [] Int)) (f) (def f (fn [] 1))")

    assert message =~ "usado antes da definição"
  end

  test "display flattens unions and omits open links in intersections with a known bound" do
    union = {:Union, [{:Union, [:Str, :Int]}, {:Union, [:Int, :Str]}]}
    assert Type.format(union) == "(U Str Int)"

    assert Type.format({:Intersection, [{:infer, 1}, {:Union, [:Int, :Float]}]}) ==
             "(U Int Float)"
  end
end
