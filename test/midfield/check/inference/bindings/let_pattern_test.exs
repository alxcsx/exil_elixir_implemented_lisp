defmodule Midfield.Check.Inference.Bindings.LetPatternTest do
  use ExUnit.Case, async: true

  import Midfield.Check.TestHelpers, only: [assert_error: 2, checked!: 1]
  alias Core.Env

  test "infere vínculos de um padrão aninhado com descarte" do
    env =
      checked!("""
      (def result (let [[a {:value b :ignored _}] [1 {:value "x" :ignored :nil}] _ 42] [a b]))
      """)

    assert %{type: {:Tuple, [:Int, :Str]}} = Env.get_var(env, :result)
    assert_error("(let [_ 42] _)", "identificador não declarado: _")
  end

  test "usa a união dos campos e desdobra um alias recursivo" do
    {:ok, _, env} =
      Pipeline.run("""
      (import List)
      (spec input (U {:value Int} {:value Str}))
      (def input {:value 42})
      (def result (let [{:value x} input] x))
      (def-type Chain {:next (List Chain)})
      (spec node Chain)
      (def node {:next (list)})
      (def children (let [{:next nx} node] nx))
      """)

    assert %{type: {:Union, [:Int, :Str]}} = Env.get_var(env, :result)
    assert %{type: {:List, {:Rec, _, _}}} = Env.get_var(env, :children)
  end

  test "rejeita padrões que a forma do valor não garante" do
    assert_error("(let [[x] [1 2]] x)", "padrão de let exige")
    assert_error("(let [{:missing x} {:present 1}] x)", "padrão de let exige")
    assert_error("(let [[x] (as [1] Unknown)] x)", "recebeu Unknown")
    assert_error("(let [{:x x} (if :true {:x 1} {:y 2})] x)", "padrão de let exige")
    assert_error("(let [[1] [1]] 0)", "padrão de let espera identificador")
    assert_error("(let [[a {:x a}] [1 {:x 2}]] a)", "declaração duplicada de a")
  end
end
