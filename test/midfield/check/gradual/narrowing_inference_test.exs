defmodule Midfield.Check.Gradual.NarrowingInferenceTest do
  use ExUnit.Case, async: true

  alias Core.Type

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

  test "narrowing retains information in structural types and in the false branch" do
    open = {:infer, 1}
    tuple = {:Tuple, [open]}
    map = {:Map, %{key: {:List, open}}}
    assert Type.overlap?(open, :Int)
    assert Type.refine({:Union, [tuple, :Str]}, {:Tuple, [:Int]}) == {:Tuple, [:Int]}
    assert Type.refine(map, {:Map, %{key: {:List, :Int}}}) == {:Map, %{key: {:List, :Int}}}
    assert Type.subtract(map, {:Map, %{key: {:List, :Int}}}) == map

    assert {:ok, [{3, "text"}], _} =
             Pipeline.run("""
             (def check (fn [x] (if (is? x Int) (+ x 1) x)))
             (def increment (fn [x] (assert (is? x Int) "esperava Int") (+ x 1)))
             [(increment 2) (check "text")]
             """)
  end

  test "exhaustive type-case infers the union of the input cases" do
    source = "(def visit (fn [x] (type-case x (case Int n n) (case Str s 0))))"
    assert {:ok, [{3, 0}], _} = Pipeline.run(source <> ~S| [(visit 3) (visit "text")]|)
    assert {:error, message} = Pipeline.run(source <> " (visit :ok)")
    assert message =~ "esperado (U Int Str)"
    assert {:ok, [value], _} = Pipeline.run(source)
    assert inspect(value) == "#Função<(-> [(U Int Str)] Int)>"
  end

  test "a Dynamic callable narrowed by arity still checks its arguments" do
    source = """
    (spec f Dynamic)
    (def f (fn [n] (/ n 2)))
    """

    assert {:ok, [3], _} =
             Pipeline.run(source <> "(if (is? f (-> [Int] Int)) (f 6) 0)")

    assert {:error, message} =
             Pipeline.run(source <> ~S|(if (is? f (-> [Int] Int)) (f "text") 0)|)

    assert message =~ ~s(esperado Int, recebido "text")
    assert message =~ "erro de conversão"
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

  test "a function spec narrows a Dynamic value and checks its return" do
    source = """
    (spec source Dynamic)
    (def source (fn [n] n))
    (spec f (-> [Int] Int))
    (def f source)
    """

    assert {:ok, [3], _} = Pipeline.run(source <> "(f 3)")

    assert {:error, message} =
             source
             |> String.replace("(fn [n] n)", ~S|(fn [n] "text")|)
             |> Kernel.<>("(f 3)")
             |> Pipeline.run()

    assert message =~ ~s(esperado Int, recebido "text")
  end

  test "display flattens unions and omits open links in intersections with a known bound" do
    union = {:Union, [{:Union, [:Str, :Int]}, {:Union, [:Int, :Str]}]}
    assert Type.format(union) == "(U Str Int)"

    assert Type.format({:Intersection, [{:infer, 1}, {:Union, [:Int, :Float]}]}) ==
             "(U Int Float)"
  end
end
