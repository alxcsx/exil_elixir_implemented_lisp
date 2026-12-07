defmodule Stdlib.AstTest do
  use ExUnit.Case, async: true

  describe "Ast module import and construction" do
    test "imports Ast and constructs nodes" do
      code = """
      (import Ast as ast)
      (def node (ast/id :my_var))
      (def int-node (ast/int 100))
      [(ast/id? node) (ast/name node) (ast/literal? int-node) (ast/value int-node) (ast/type int-node)]
      """

      assert {:ok, results, _env} = Pipeline.run(code)
      assert {true, :my_var, true, 100, :Int} = List.last(results)
    end

    test "constructs call nodes and evaluates macros built with Ast" do
      code = """
      (import Ast as ast)

      (def-macro make-sum [a b]
        (ast/call (ast/id :+) a b))

      (def compute (fn [x] (make-sum x (ast/int 40))))
      (compute 2)
      """

      assert {:ok, results, _env} = Pipeline.run(code)
      assert 42 = List.last(results)
    end

    test "works with list argument calling convention in ast/call" do
      code = """
      (import Ast as ast)

      (def-macro make-sum-list [a b]
        (ast/call (ast/id :+) [a b]))

      (def compute (fn [x] (make-sum-list x (ast/int 10))))
      (compute 5)
      """

      assert {:ok, results, _env} = Pipeline.run(code)
      assert 15 = List.last(results)
    end

    test "nó literal de Int só fornece Int na passagem pela FFI" do
      source = "(import Ast as ast) (spec f (-> [Int] Int)) (def f (fn [x] x)) "

      assert {:error, message} = Pipeline.run(source <> "(f (ast/int 40))")
      assert message =~ "argumento de f"
      assert {:ok, results, _} = Pipeline.run("(import Ast as ast) (+ (ast/int 40) 2)")
      assert 42 = List.last(results)
      assert {:error, message} = Pipeline.run("(import Ast as ast) (+ (ast/str \"x\") 2)")
      assert message =~ "argumento de +"
    end

    test "constructs tuples and maps" do
      code = """
      (import Ast as ast)
      (def t (ast/tuple [(ast/int 1) (ast/int 2)]))
      (def m (ast/map {:a (ast/int 10)}))
      (def l (ast/lst [(ast/int 1)]))
      [(ast/tuple? t) (ast/map? m) (ast/lst? l)]
      """

      assert {:ok, results, _env} = Pipeline.run(code)
      assert {true, true, true} = List.last(results)
    end

    test "predicados leem a marca do nó sem desembrulhar literais" do
      code = """
      (import Ast as ast)
      (import List)
      [(ast/module? (ast/module :Demo (list (ast/int 1))))
       (ast/module? (ast/id :Demo))
       (ast/literal? (ast/int 42))
       (ast/literal? 42)
       (ast/id? {:__struct__ (ast/key :Elixir.Core.AST.Identifier)})
       (ast/map? {:value 1})]
      """

      assert {:ok, results, _} = Pipeline.run(code)
      assert {true, false, true, false, false, false} = List.last(results)
    end

    test "type checker enforces specs on Ast functions" do
      bad_arg = """
      (import Ast as ast)
      (ast/int "not an int")
      """

      assert {:error, msg} = Pipeline.run(bad_arg)
      assert msg =~ "argumento de ast/int tem tipo Str, esperado Int"

      bad_type = """
      (import Ast as ast)
      (ast/literal 10 :Unknown)
      """

      assert {:error, msg} = Pipeline.run(bad_type)
      assert msg =~ "argumento de ast/literal tem tipo :Unknown"
    end
  end
end
