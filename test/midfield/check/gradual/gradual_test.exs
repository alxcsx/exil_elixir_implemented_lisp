defmodule Midfield.Check.Gradual.GradualTest do
  use ExUnit.Case, async: true

  alias Core.Type

  test "Dynamic consistency is nontransitive and separate from subtyping" do
    refute Type.subtype?(:Str, :Dynamic)
    refute Type.subtype?(:Dynamic, :Int)
    assert Type.subtype?(:Str, :Unknown)
    assert Type.consistent?(:Str, :Dynamic)
    assert Type.consistent?(:Dynamic, :Int)
    refute Type.consistent?(:Str, :Int)
    assert Type.consistent?({:List, :Dynamic}, {:List, :Int})
    assert Type.refine({:List, :Dynamic}, {:List, :Int}) == {:List, :Int}
    assert Type.subtract({:Union, [:Dynamic, :Str]}, :Str) == :Dynamic
  end

  test "Any is removed and Unknown requires narrowing" do
    assert {:error, message} = Pipeline.run("(spec x Any) (def x 1)")
    assert message =~ "Any foi removido; use Unknown ou Dynamic"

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

  test "narrowing checks values before invoking a static operation" do
    assert {:error, ~s(erro de conversão na linha 5: esperado Int, recebido "a")} =
             Pipeline.run("""
             (spec dinamizar (-> [Str] Dynamic))
             (def dinamizar (fn [s] s))
             (spec converter (-> [Int] Int))
             (def converter (fn [n] (/ n 2)))
             (converter (dinamizar "a"))
             """)
  end

  test "generic bounds hold for Dynamic arguments" do
    source = """
    (spec id (forall [(A Int)] (-> [A] A)))
    (def id (fn [n] n))
    (spec n Dynamic)
    """

    assert {:ok, [4], _} = Pipeline.run(source <> "(def n 4) (id n)")

    assert {:error, message} = Pipeline.run(source <> ~S|(def n "a") (id n)|)
    assert message =~ ~s(esperado Int, recebido "a")
    assert message =~ "erro de conversão"
  end

  test "Dynamic preserves closure bounds and callback results" do
    for source <- [
          ~S|(spec f Dynamic) (def f (fn [n] (/ n 1))) (f "a")|,
          ~S|(def aplica (fn [f x] (f x))) (spec g Dynamic) (def g (fn [x] "a")) (/ (aplica g 1) 1)|
        ] do
      assert {:error, message} = Pipeline.run(source)
      assert message =~ ~s(erro de conversão na linha 1: esperado Int, recebido "a")
    end
  end

  test "structural narrowing checks containers and adapts callbacks" do
    assert {:error, message} =
             Pipeline.run("""
             (spec dado Dynamic)
             (def dado {:v [(list 1 "a")]})
             (spec n {:v [(List Int)]})
             (def n dado)
             """)

    assert message =~ "esperado {:v [(List Int)]}"

    assert {:error, message} =
             Pipeline.run("""
             (spec aceitar (-> [(-> [Dynamic] Dynamic)] Dynamic))
             (def aceitar (fn [g] (g "a")))
             (aceitar (fn [n] (/ n 1)))
             """)

    assert message =~ ~s(esperado Int, recebido "a")
    assert message =~ "erro de conversão"
  end

  test "unions and intersections preserve gradual and static branches" do
    assert {:ok, [{2, 3, "a"}], _} =
             Pipeline.run("""
             (spec x (U Str Dynamic))
             (def x 4)
             (spec y (& Int Dynamic))
             (def y 6)
             (spec f (-> [Int] Int))
             (spec f (-> [Dynamic] Dynamic))
             (def f (fn [v] v))
             (spec z Dynamic)
             (def z "a")
             [(type-case x (case Int n (/ n 2)) (case Str s 0)
                (case Symbol k 0) (else 0)) (/ y 2) (f z)]
             """)
  end

  test "is? tests compound types and distinguishes AST nodes from literals" do
    assert {:ok, [_, {true, true, true, true, false}], _} =
             Pipeline.run("""
             (import Ast as ast)
             [(is? (list 1 2) (List Int))
              (is? [1 "a"] [Int Str])
              (is? {:v :ok} {:v :ok})
              (is? (fn [x] x) (-> [Int] Str))
              (is? (ast/int 3) Int)]
             """)

    assert {:error, message} =
             Pipeline.run("(spec fingir (-> [Unknown Unknown] (Narrows 0 1)))")

    assert message =~ "assinatura de predicado inválida ou fora do Prelude"
  end

  test "the checker generates let, if and fn for a Dynamic call" do
    alias Core.AST.{Identifier, List, Module, Tuple}

    {:ok, forms} = Parser.parse("(spec f Dynamic) (def f (fn [x] x)) (f 1)")
    env = %{Core.Env.new(Pipeline.base_env()) | current_module: :__main__}

    {:ok, expanded, env} =
      Midfield.Macros.MacroExpander.run(%Module{name: :__main__, body: forms}, env)

    {:ok, desugared} = Midfield.Desugar.Desugar.run(expanded)
    {:ok, %Module{body: [_definition, call]}, _} = Midfield.Check.TypeChecker.run(desugared, env)

    assert %List{
             elements: [
               %List{
                 elements: [
                   %Identifier{name: :let},
                   %Tuple{},
                   %List{
                     elements: [
                       %Identifier{name: :if},
                       _guard,
                       %List{elements: [%Identifier{name: :fn} | _]},
                       _failure
                     ]
                   }
                 ]
               },
               _argument
             ]
           } = call
  end
end
