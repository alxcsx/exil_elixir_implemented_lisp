defmodule Midfield.Check.Inference.Forms.NamespacesTest do
  use ExUnit.Case, async: true

  alias Core.AST.Identifier

  test "o parser separa o nome de um prefixo aninhado e mantém o operador / local" do
    assert {:ok,
            [
              %Identifier{module: :Type, name: :prev},
              %Identifier{module: :"A/B", name: :c},
              %Identifier{module: nil, name: :/}
            ]} = Parser.parse("Type/prev A/B/c /")
  end

  test "funções, tipos e macros passam pela resolução de módulos aninhados e aliases" do
    assert {:ok, [_, nil, {42, 42, 40, 42}], _} =
             Pipeline.run("""
             (def-module A
               (def-module B
                 (def-type Count Int)
                 (spec inc (-> [Count] Count))
                 (def inc (fn [n] (+ n 1)))
                 (def-macro step [x] (quote (Prelude/+ (unquote x) 1)))))
             (import A/B)
             (import A/B as b)
             (spec value b/Count)
             (def value (A/B/inc 41))
             (let [inc (fn [n] n)] [value (b/step 41) (inc 40) (b/inc 41)])
             """)
  end

  test "is? estreita a referência qualificada usada no ramo" do
    assert {:ok, [_, 42], _} =
             Pipeline.run("""
             (def-module Lib (spec value Unknown) (def value 41))
             (import Lib as lib)
             (if (is? lib/value Int) (+ lib/value 1) 0)
             """)
  end

  test "Type/prev resolve aliases em valores, tipos genéricos e specs" do
    assert {:ok, [{42, true, "ok"}], _} =
             Pipeline.run("""
             (import Type as Earlier)
             (def x 40)
             (def x (+ (Earlier/prev x) 2))
             (def-type Box (forall [A] (List A)))
             (def-type Box (forall [A] {:value ((Earlier/prev Box) A)}))
             (spec id (-> [Int] Int))
             (spec id (& (Earlier/prev id) (-> [Str] Str)))
             (def id (fn [n] n))
             [x (<: {:value (List Int)} (Box Int)) (id "ok")]
             """)
  end

  test "um alias chamado Type pode resolver uma função comum chamada prev" do
    assert {:ok, [_, {42, 41}], _} =
             Pipeline.run("""
             (def-module Other (def prev (fn [n] (+ n 2))))
             (import Type as Earlier)
             (import Other as Type)
             (def x 40)
             (def x (+ (Earlier/prev x) 1))
             [(Type/prev 40) x]
             """)
  end
end
