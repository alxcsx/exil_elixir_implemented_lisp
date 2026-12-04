defmodule Stdlib.ReflectionTest do
  use ExUnit.Case, async: true

  test "type-info devolve AST de tipos em execução e em corpo de macro" do
    runtime_code = """
    (import Reflection)
    (def-type Box (forall [A] {:val A}))
    [(type-info (type-of (-> [Int] Str)))
     (type-info (get-type {:a 1}))
     (type-info (type-of (Box Int)))]
    """

    assert {:ok, [{fn_ast, map_ast, box_ast}], _} = Pipeline.run(runtime_code)
    assert "(-> [Int] Str)" == Core.SourceFormatter.format([fn_ast])
    assert "{:a Int}" == Core.SourceFormatter.format([map_ast])
    assert "{:val Int}" == Core.SourceFormatter.format([box_ast])

    macro_code = """
    (import Reflection)
    (def-module M (def-type Secret (-> [Int] Int)))
    (import M as Alias)
    (def-type Box (forall [A] {:val A}))
    (def-type T Int)
    (def-type T {:x (Type/prev T)})
    (def-type IntList (U :nil {:head Int :tail IntList}))
    (def-macro describe-type [t]
      (quote (quote (unquote (type-info t)))))
    [(describe-type Alias/Secret)
     (describe-type (Box Str))
     (describe-type T)
     (describe-type IntList)]
    """

    assert {:ok, [_, {secret_ast, box_str_ast, t_ast, rec_ast}], _} =
             Pipeline.run(macro_code)

    assert "(-> [Int] Int)" == Core.SourceFormatter.format([secret_ast])
    assert "{:val Str}" == Core.SourceFormatter.format([box_str_ast])
    assert "{:x Int}" == Core.SourceFormatter.format([t_ast])
    assert "(U :nil {:head Int :tail IntList})" == Core.SourceFormatter.format([rec_ast])
  end

  test "type-info rejeita nome desconhecido com erro claro" do
    code = """
    (import Reflection)
    (def-macro show [t] (type-info t))
    (show MissingType)
    """

    assert {:error, msg} = Pipeline.run(code)
    assert msg =~ "tipo não declarado: MissingType"
  end

  test "switch sem else aceita alias def-type com função e alias recursivo com função" do
    alias_code = """
    (def-type Handler (-> [Int] Int))
    (spec f (-> [(-> [Unknown] Unknown)] Unknown))
    (def f (fn [g] (switch g (case [Handler h] (h 1)))))
    (f (fn [x] x))
    """

    assert {:ok, [1], _} = Pipeline.run(alias_code)

    recursive_code = """
    (def-type RecFn (U :nil [(-> [Int] Int) RecFn]))
    (spec f (-> [(U :nil [(-> [Unknown] Unknown) RecFn])] Int))
    (def f (fn [x] (switch x (case [:nil _] 0) (case [RecFn _] 1))))
    [(f :nil) (f [(fn [x] x) :nil])]
    """

    assert {:ok, [{0, 1}], _} = Pipeline.run(recursive_code)
  end
end
