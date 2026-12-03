defmodule Midfield.Check.Inference.Calls.DispatchTest do
  use ExUnit.Case, async: true

  import Midfield.Check.TestHelpers, only: [assert_error: 2, check: 1, checked!: 1]

  alias Core.Env

  describe "chamadas de funções compostas" do
    test "preserva limites de funções em condicionais e retornos" do
      for source <- [
            "(def f (if :true (fn [x] (+ x 1)) (fn [x] (- x 1)))) (f \"not-a-number\")",
            "(def g (if :true (fn [x] (+ x 1)) 0)) (g \"no\")",
            "(def maker (fn [] (fn [x] (+ x 1)))) ((maker) \"no\")",
            "(def maker (fn [] (if :true (fn [x] (+ x 1)) (fn [x] (- x 1))))) ((maker) \"no\")"
          ] do
        assert {:error, _} = check(source)
      end

      checked!("(def f (if :true (fn [x] (+ x 1)) (fn [x] (- x 1)))) (f 2)")
    end

    test "conflito entre chamada e spec identifica parâmetro, tipos e linhas" do
      message =
        assert_error(
          """
          (spec g (-> [(-> [Int] Int)] Int))
          (def g (fn [h] (h 1)))
          (def bad (fn [x]
            (x "hello")
            (g x)))
          (bad (fn [n] (/ n 2)))
          """,
          "parâmetro x"
        )

      assert message =~ "Str"
      assert message =~ "Int"
      assert message =~ "linha 4"
      assert message =~ "linha 5"
    end

    test "verifica cada membro de uma sobrecarga" do
      checked!(
        "(spec id (& (-> [Int] Int) (-> [Str] Str))) (def id (fn [x] x)) (id 1) (id \"x\")"
      )

      assert_error("(spec f (& (-> [Int] Int) (-> [Str] Str))) (def f (fn [x] 1))", "retorno")
    end

    test "união de funções aceita somente argumentos válidos para todos" do
      checked!(
        "(spec f (-> [(U (-> [Int] Int) (-> [Int] Str))] (U Int Str))) (def f (fn [g] (g 1)))"
      )

      assert_error(
        "(spec f (-> [(U (-> [Int] Int) (-> [Str] Str))] Unknown)) (def f (fn [g] (g 1)))",
        "argumentos incompatíveis"
      )
    end

    test "usos incompatíveis de parâmetro citam ambas as linhas" do
      message = assert_error("(def f (fn [g]\n  (g 1)\n  (g \"x\")))", "chamadas incompatíveis")
      assert message =~ "linha 2"
      assert message =~ "linha 3"
    end
  end

  describe "aridade e chamadas" do
    test "o pipeline disponibiliza operações aritméticas no ambiente pai" do
      assert {:ok, _results, env} = Pipeline.run("(+ 1 2)")

      assert %{
               type:
                 {:Fn, [{:Union, [:Int, :Float]}, {:Union, [:Int, :Float]}],
                  {:Union, [:Int, :Float]}},
               arity: 2,
               signature: %{bounds: %{A: {:Union, [:Int, :Float]}}}
             } = Env.get_var(env, :+)
    end

    test "operações aritméticas aceitam exatamente dois argumentos" do
      for name <- ["+", "-", "*", "/", "**"] do
        checked!("(#{name} 1 2)")
        assert_error("(#{name} 1)", "espera 2 argumento(s), recebeu 1")
        assert_error("(#{name} 1 2 3)", "espera 2 argumento(s), recebeu 3")
      end
    end

    test "funções declaradas, locais e anônimas mantêm sua aridade" do
      checked!("(def f (fn [x y] x)) (f 1 2)")
      assert_error("(def f (fn [x y] x)) (f 1)", "f espera 2 argumento(s)")
      assert_error("(let [f (fn [x] x)] (f))", "f espera 1 argumento(s)")
      assert_error("((fn [x] x) 1 2)", "função anônima espera 1 argumento(s)")
    end

    test "funções com parâmetro final após | aceitam os argumentos restantes" do
      checked!("(def first (fn [x | rest] x)) (first 1) (first 1 2 3)")
      checked!("(let [first (fn [x | rest] x)] (first 1 2))")
      assert_error("(def first (fn [x | rest] x)) (first)", "espera ao menos 1 argumento(s)")
    end

    test "um valor de tipo conhecido que não é função não pode ser chamado" do
      assert_error("(def answer 42) (answer 1)", "não pode ser chamado")
      assert_error("(def point [1 2]) (point 1)", "não pode ser chamado")
    end

    test "valores Unknown permanecem permissivos quando a aridade é desconhecida" do
      checked!("(fn [f] (f 1 2 3))")
    end
  end

  describe "funções como valores" do
    test "uma assinatura de função pode ser tipo de parâmetro e de alias" do
      source =
        "(def-type Converter (-> [Int] Int)) " <>
          "(spec apply (-> [Converter Int] Int)) " <>
          "(def apply (fn [f x] (f x)))"

      env = checked!(source <> " (apply (fn [x] 1) 2)")
      assert %{type: {:Fn, [{:Fn, [:Int], :Int}, :Int], :Int}} = Env.get_var(env, :apply)

      assert_error(source <> " (apply (fn [x y] 1) 2)", "argumento de apply")
      assert_error(source <> " (apply (fn [x] 1) \"bad\")", "argumento de apply")
    end

    test "uma função retornada por outra mantém aridade e tipos dos argumentos" do
      source =
        "(spec make (-> [] (-> [Int] Str))) " <>
          "(def make (fn [] (fn [x] \"ok\")))"

      checked!(source <> " ((make) 1)")
      assert_error(source <> " ((make) 1 2)", "espera 1 argumento(s)")
      assert_error(source <> " ((make) \"bad\")", "argumento")
    end

    test "entrada mais geral e retorno mais específico permitem substituição" do
      source =
        "(def-type Narrow {:value Str}) (def-type Wide {:value Str :other Int}) " <>
          "(spec candidate (-> [Narrow] Wide)) " <>
          "(def candidate (fn [x] {:value \"ok\" :other 1})) " <>
          "(spec use (-> [(-> [Wide] Narrow)] Narrow)) " <>
          "(def use (fn [f] (f {:value \"ok\" :other 1})))"

      checked!(source <> " (use candidate)")
    end

    test "entrada mais restrita não substitui uma função que aceita entrada geral" do
      source =
        "(def-type Narrow {:value Str}) (def-type Wide {:value Str :other Int}) " <>
          "(spec candidate (-> [Wide] Narrow)) " <>
          "(def candidate (fn [x] {:value \"ok\"})) " <>
          "(spec use (-> [(-> [Narrow] Narrow)] Narrow)) " <>
          "(def use (fn [f] (f {:value \"ok\"})))"

      assert_error(source <> " (use candidate)", "argumento de use")
    end

    test "retorno mais geral não substitui uma função que promete retorno específico" do
      source =
        "(def-type Narrow {:value Str}) (def-type Wide {:value Str :other Int}) " <>
          "(spec candidate (-> [Narrow] Narrow)) " <>
          "(def candidate (fn [x] {:value \"ok\"})) " <>
          "(spec use (-> [(-> [Narrow] Wide)] Wide)) " <>
          "(def use (fn [f] (f {:value \"ok\"})))"

      assert_error(source <> " (use candidate)", "argumento de use")
    end
  end
end
