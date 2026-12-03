defmodule Midfield.Check.Inference.Calls.OverloadTest do
  use ExUnit.Case, async: true

  import Midfield.Check.TestHelpers, only: [assert_error: 2, check: 1, checked!: 1]

  test "rejeita chamada de variável rígida dentro de função inferida" do
    assert_error(
      "(spec f (forall [A] (-> [A] Int))) (def f (fn [x] ((fn [y] (x 1) 0) 0))) (f 42)",
      "valor do tipo A não pode ser chamado"
    )
  end

  test "retornos equivalentes de sobrecargas não viram Never" do
    assert_error(
      ~S|(spec f (-> [Int] (& {:a Int} {:b Str})))
    (spec-overload f (-> [Str] {:a Int :b Str}))
    (def f (fn [x] {:a 1 :b "hi"}))
    (/ (f (if :true 1 "a")) 2)|,
      "argumento de /"
    )
  end

  test "sobrecargas cobrem uniões e validam aridades" do
    source = "(spec f (-> [Int] Int)) (spec-overload f (-> [Float] Float)) (def f (fn [x] x))"
    checked!(source <> " (f (if :true 1 1.0))")
    assert_error(source <> " (f (if :true 1 \"x\"))", "argumentos incompatíveis")
    assert_error("(spec f (-> [Int] Int)) (spec-overload f (-> [Int Int] Int))", "mesma aridade")
  end

  test "variável sem solução contravariante é rejeitada" do
    source = "(spec f (forall [A] (-> [] (-> [A] Int)))) (def f (fn [] (fn [x] 1)))"
    assert_error(source <> " (f)", "sem solução")
  end

  describe "genéricos com limites inferidos" do
    test "propaga limites por listas e mapas" do
      list =
        ~S|(spec apply-int (forall [(A Int)] (-> [(List A)] Int))) (def apply-int (fn [xs] 1)) (def bad (fn [x] (apply-int x)))|

      checked!(list <> " (bad (list 1))")
      assert {:error, _} = check(list <> ~S| (bad (list "not-int"))|)

      map =
        ~S|(spec pega (forall [(A Int)] (-> [{:v A}] Int))) (def pega (fn [m] 1)) (def f (fn [x] (pega {:v x})))|

      checked!(map <> " (f 7)")
      assert {:error, _} = check(map <> ~S| (f "a")|)
    end
  end

  test "assinaturas diferentes podem compartilhar um corpo BEAM" do
    source = """
    (spec id (& (-> [Int] Int) (-> [Str] Str)))
    (def id (fn [x] x))
    [(id 42) (id "texto")]
    """

    assert {:ok, [{42, "texto"}], _} = Pipeline.run(source)
    assert {:ok, [module]} = Pipeline.expand(source, expansion: :typed)
    refute inspect(Backend.Compiler.abstract(module), limit: :infinity) =~ ":dispatch_overload"
  end

  test "cada assinatura preserva o tipo refletido de seu fechamento" do
    source = """
    (spec build (& (-> [Int] (-> [] Int)) (-> [Str] (-> [] Str))))
    (def build (fn [x] (fn [] x)))
    [(instance-of? (build 42) (-> [] Int))
     (instance-of? (build "texto") (-> [] Str))]
    """

    assert {:ok, [{true, true}], _} = Pipeline.run(source)
    assert {:ok, [module]} = Pipeline.expand(source, expansion: :typed)
    assert inspect(Backend.Compiler.abstract(module), limit: :infinity) =~ ":dispatch_overload"
  end

  describe "cobertura e seleção de sobrecargas" do
    test "sobrecarga cobre combinação de argumentos em união e rejeita combinação descoberta" do
      covered = """
      (spec f (-> [Int] Int))
      (spec-overload f (-> [Str] Str))
      (def f (fn [x] x))
      (spec g (-> [(U Int Str)] (U Int Str)))
      (def g (fn [x] (f x)))
      """

      assert {:ok, _module, _env} = check(covered)

      uncovered = """
      (spec f (-> [Int] Int))
      (spec-overload f (-> [Str] Str))
      (def f (fn [x] x))
      (spec g (-> [(U Int Bool)] (U Int Bool)))
      (def g (fn [x] (f x)))
      """

      assert_error(uncovered, "argumentos incompatíveis com a sobrecarga")
    end

    test "sobrecarga com membros polimórficos limitados resolve e rejeita via Core.Infer" do
      source = """
      (spec f (forall [(A Int)] (-> [A] A)))
      (spec-overload f (forall [(B Str)] (-> [B] B)))
      (def f (fn [x] x))
      [(f 1) (f "ok")]
      """

      assert {:ok, _module, _env} = check(source)

      bad = """
      (spec f (forall [(A Int)] (-> [A] A)))
      (spec-overload f (forall [(B Str)] (-> [B] B)))
      (def f (fn [x] x))
      (f :nao)
      """

      assert_error(bad, "argumentos incompatíveis com a sobrecarga")
    end

    test "sobrecarga estática com múltiplos candidatos escolhe o primeiro" do
      source = """
      (spec f (-> [Int] Int))
      (spec-overload f (-> [Num] Num))
      (def f (fn [x] x))
      (spec g (-> [Int] Int))
      (def g (fn [x] (f x)))
      """

      assert {:ok, _module, _env} = check(source)
    end
  end
end
