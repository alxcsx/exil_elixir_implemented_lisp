defmodule Midfield.Check.Inference.Calls.HigherOrderTest do
  use ExUnit.Case, async: true

  test "a nonrecursive function can return a function" do
    assert {:ok, [3], _} = Pipeline.run("(def const (fn [x] (fn [y] x))) 3")
  end

  test "generic function arguments can be reversed" do
    source =
      ~S|(spec map-one (forall [A B] (-> [A (-> [A] B)] B))) (def map-one (fn [x f] (f x))) (map-one 1 (fn [n] (+ n 1)))|

    assert {:ok, [2], _} = Pipeline.run(source)
  end

  @accepted [
    {"apply-one",
     ~S|(def apply-one (fn [f x] (f x))) [(apply-one (fn [n] (+ n 1)) 1) (apply-one (fn [s] s) "oi")]|,
     {2, "oi"}},
    {"composition",
     ~S|(def compose (fn [f g] (fn [x] (f (g x))))) (def inc (fn [x] (+ x 1))) ((compose inc inc) 1)|,
     3},
    {"two applications", ~S|(def twice (fn [f x] (f (f x)))) (twice (fn [n] (+ n 1)) 1)|, 3},
    {"constant", ~S|(def const (fn [x] (fn [y] x))) (+ ((const 1) "a") 2)|, 3},
    {"generic map",
     ~S|(spec map-one (forall [A B] (-> [(-> [A] B) A] B))) (def map-one (fn [f x] (f x))) (map-one (fn [n] (+ n 1)) 1)|,
     2},
    {"identity",
     ~S|(def apply-one (fn [f x] (f x))) (def id (fn [x] x)) [(+ (apply-one id 1) 1) (apply-one id "a")]|,
     {2, "a"}},
    {"two arguments", ~S|(def apply-two (fn [f x y] (f x y))) (apply-two + 1 2)|, 3},
    {"recursion",
     ~S|(def repeat (fn [f n x] (if (== n 0) x (repeat f (- n 1) (f x))))) (repeat (fn [n] (* n 2)) 3 1)|,
     8}
  ]

  for {name, source, result} <- @accepted do
    test "accepts #{name}" do
      assert {:ok, [unquote(Macro.escape(result))], _} = Pipeline.run(unquote(source))
    end
  end

  @rejected [
    {"incompatible composition",
     ~S|(def compose (fn [f g] (fn [x] (f (g x))))) (def add-one (fn [x] (+ x 1))) ((compose add-one (fn [x] "a")) 1)|},
    {"incompatible map",
     ~S|(spec map-one (forall [A B] (-> [(-> [A] B) A] B))) (def map-one (fn [f x] (f x))) (map-one (fn [n] (+ n 1)) "a")|},
    {"rank one", ~S|(def use-both (fn [f] [(f 1) (f "a")]))|}
  ]

  for {name, source} <- @rejected do
    test "rejects #{name}" do
      assert {:error, _} = Pipeline.run(unquote(source))
    end
  end

  test "retains dependencies of nested functions" do
    sources = [
      ~S|(def pair (fn [x] (let [g (fn [y] x)] (g 0)))) (+ (pair "a") 1)|,
      ~S|(def apply-one (fn [f x] (f x))) (apply-one (fn [n] (+ n 1)) "a")|,
      ~S|(def f (fn [g] (+ (g 1) 1))) (f (fn [n] "t"))|,
      ~S|(def mk (fn [x] (fn [f] (f x)))) ((mk "a") (fn [n] (+ n 1)))|
    ]

    for source <- sources, do: assert({:error, _} = Pipeline.run(source))
  end

  test "retains dependencies in returned closures" do
    source = ~S|(def save (fn [f] (fn [] (f 1)))) ((save (fn [n] (+ n 1))))|
    assert {:ok, [2], _} = Pipeline.run(source)
  end
end
