defmodule Midfield.Check.Inference.Forms.FormsTest do
  use ExUnit.Case, async: true

  import Midfield.Check.TestHelpers, only: [assert_error: 2, checked!: 1]

  alias Core.Env

  describe "resolução de nomes e escopos" do
    test "rejeita uso sem declaração, informando o nome e a linha" do
      assert_error("(def x 1)\nunknown", "identificador não declarado: unknown na linha 2")
    end

    test "uma declaração posterior não valida um uso anterior" do
      assert_error("future\n(def future 1)", "identificador não declarado: future na linha 1")
    end

    test "def disponibiliza o nome para expressões seguintes e permite sombreamento posicional" do
      env = checked!("(def value 1) value")
      assert %{type: :Int} = Env.get_var(env, :value)
      env = checked!("(def value 1) (def value \"ok\") value")
      assert %{type: :Str} = Env.get_var(env, :value)
    end

    test "formas especiais e tipos primitivos não podem ser declarados pelo programa" do
      for name <- ["def", "Int"] do
        assert_error("(def #{name} 1)", "identificador reservado")
      end
    end

    test "list é uma função comum do Prelude e pode ser sombreada no módulo" do
      assert {:ok, [42], env} = Pipeline.run("(def list (fn [x] x)) (list 42)")
      assert %{arity: 1} = Env.get_var(env, :list)
      assert_error("(def list (fn [x] x)) (list 1 2)", "list espera 1 argumento(s)")
    end

    test "nomes aritméticos vêm do ambiente pai e podem ser sombreados no módulo" do
      env = checked!("(def + (fn [x] x)) (+ 1)")
      assert %{arity: 1} = Env.get_var(env, :+)
      assert_error("(def + (fn [x] x)) (+ 1 2)", "+ espera 1 argumento(s)")
    end

    test "a função pode referir-se ao próprio nome, mas um valor comum não" do
      checked!("(def loop (fn [x] (loop x)))")
      assert_error("(def value value)", "identificador não declarado: value")
    end

    test "parâmetros de fn enxergam o módulo, não escapam e não podem repetir nomes" do
      checked!("(def offset 1) (fn [x] (+ x offset))")
      assert_error("(fn [x x] x)", "declaração duplicada de x")
      assert_error("(fn [1] 1)", "parâmetros devem ser identificadores")
      assert_error("(fn [def] def)", "identificador reservado def")
      assert_error("(fn [Int] Int)", "identificador reservado Int")

      assert_error(
        "(def-type Custom Int) (fn [Custom] Custom)",
        "nome de variável coincide com tipo: Custom"
      )

      assert_error("(fn [x] x) x", "identificador não declarado: x")
    end

    test "let permite sombreamento e bindings sequenciais sem vazamento" do
      checked!("(def x 1) (let [x 2 y x] y) x")
      assert_error("(let [x y y 1] x)", "identificador não declarado: y")
      assert_error("(let [x 1 x 2] x)", "declaração duplicada de x")
      assert_error("(let [x 1] x) x", "identificador não declarado: x")
    end

    test "tuplas e mapas validam usos" do
      checked!("(quote missing)")
      assert_error("[missing]", "identificador não declarado: missing")
      assert_error("{:key missing}", "identificador não declarado: missing")
    end
  end

  describe "tipos evidentes e listas" do
    test "infere tipos de literais e das estruturas com sintaxe própria" do
      env =
        checked!(
          "(def integer 1) (def decimal 1.5) (def text \"x\") " <>
            "(def symbol :ok) (def tuple [:ok 1]) (def record {:count 1})"
        )

      assert %{type: :Int} = Env.get_var(env, :integer)
      assert %{type: :Float} = Env.get_var(env, :decimal)
      assert %{type: :Str} = Env.get_var(env, :text)
      assert %{type: {:Symbol, :ok}} = Env.get_var(env, :symbol)
      assert %{type: {:Tuple, [{:Symbol, :ok}, :Int]}} = Env.get_var(env, :tuple)
      assert %{type: {:Map, %{count: :Int}}} = Env.get_var(env, :record)
    end

    test "let e if propagam o tipo quando a expressão permite identificá-lo" do
      env = checked!("(def a (let [x 1] x)) (def b (if :true \"yes\" \"no\"))")
      assert %{type: :Int} = Env.get_var(env, :a)
      assert %{type: :Str} = Env.get_var(env, :b)
      assert_error("(if :true 1)", "if espera exatamente 3 argumentos")
    end

    test "list aceita zero ou mais elementos e infere união para tipos diferentes" do
      {:ok, _, env} =
        Pipeline.run(
          "(import List) (def empty (list)) (def ints (list 1 2 3)) (def mixed (list 1 \"a\" 2))"
        )

      assert %{type: {:List, :Never}} = Env.get_var(env, :empty)
      assert %{type: {:List, :Int}} = Env.get_var(env, :ints)
      assert %{type: {:List, {:Union, [:Int, :Str]}}} = Env.get_var(env, :mixed)
    end

    test "assinatura de lista aceita os tipos declarados e rejeita outro elemento" do
      prefix =
        "(import List) (spec consume (-> [(List (U Int Str))] Int)) (def consume (fn [xs] 1))"

      assert {:ok, _, _} = Pipeline.run(prefix <> " (consume (list 1 \"a\"))")

      int_only = "(import List) (spec consume (-> [(List Int)] Int)) (def consume (fn [xs] 1))"
      assert {:ok, _, _} = Pipeline.run(int_only <> " (consume (list))")
      assert {:error, msg} = Pipeline.run(int_only <> " (consume (list 1 \"a\"))")
      assert msg =~ "argumento de consume"
    end
  end
end
