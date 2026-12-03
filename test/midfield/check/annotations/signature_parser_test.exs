defmodule Midfield.Check.Annotations.SignatureParserTest do
  use ExUnit.Case, async: true

  import Midfield.Check.TestHelpers, only: [assert_error: 2, check: 1, checked!: 1]

  alias Core.{AST, Env}

  describe "assinaturas e aliases" do
    test "forall limitado preserva o tipo numérico nas chamadas e rejeita Str" do
      source = "(spec soma (forall [(A Num)] (-> [A A] A))) (def soma (fn [a b] (+ a b)))"
      env = checked!(source <> " (def i (soma 1 2)) (def f (soma 1.0 2.0)) (def m (soma 1 2.0))")

      assert %{type: :Int} = Env.get_var(env, :i)
      assert %{type: :Float} = Env.get_var(env, :f)
      assert %{type: {:Union, [:Int, :Float]}} = Env.get_var(env, :m)
      assert_error(source <> " (soma \"x\" 2)", "argumento de soma")
    end

    test "fn sem spec infere limite numérico sem aceitar strings" do
      source = "(def soma (fn [a b] (+ a b)))"
      env = checked!(source <> " (def i (soma 1 2)) (def m (soma 1 2.0))")

      assert %{type: :Int} = Env.get_var(env, :i)
      assert %{type: {:Union, [:Int, :Float]}} = Env.get_var(env, :m)
      assert_error(source <> " (soma \"x\" 2)", "argumento de soma")
    end

    test "spec e def-type são consumidos sem chegar à AST devolvida" do
      source =
        "(def-type Count Int) " <>
          "(spec identity (-> [Count] Count)) (def identity (fn [x] x)) (identity 1)"

      assert {:ok,
              %AST.Module{
                body: [
                  %AST.List{elements: [%AST.Identifier{name: :def} | _]},
                  %AST.List{elements: [%AST.Identifier{name: :identity} | _]}
                ]
              }, env} = check(source)

      assert :Int = Env.get_type(env, :Count)
      assert %{signature: %{args: [:Int], result: :Int}} = Env.get_var(env, :identity)
    end

    test "_ffi mantém a definição para o backend e usa a aridade informada" do
      source =
        "(spec eq (-> [Unknown Unknown] Unknown)) (def eq (_ffi :erlang :== 2)) (eq 1 \"x\")"

      assert {:ok,
              %AST.Module{
                body: [
                  %AST.List{
                    elements: [
                      %AST.Identifier{name: :def},
                      %AST.Identifier{name: :eq},
                      %AST.List{
                        elements: [%AST.Identifier{name: :_ffi} | _]
                      }
                    ]
                  },
                  _call
                ]
              }, env} = check(source)

      assert %{type: {:Fn, [:Unknown, :Unknown], :Unknown}, arity: 2} = Env.get_var(env, :eq)
      assert_error(source <> " (eq 1)", "eq espera 2 argumento(s)")
    end

    test "spec de _ffi anota tipos e exige a mesma aridade" do
      source =
        "(def-type Bool (U :true :false)) " <>
          "(spec eq (-> [Unknown Unknown] Bool)) (def eq (_ffi :erlang :== 2)) (eq 1 1)"

      assert {:ok, %AST.Module{body: [_definition, _call]}, env} = check(source)
      assert %{arity: 2, signature: %{result: {:Union, _}}} = Env.get_var(env, :eq)

      assert_error(
        "(spec eq (-> [Unknown] Unknown)) (def eq (_ffi :erlang :== 2))",
        "não corresponde à aridade do _ffi"
      )
    end

    test "_ffi exige símbolos para módulo e função e aridade não negativa" do
      for source <- [
            "(spec eq (-> [Unknown Unknown] Unknown)) (def eq (_ffi erlang :== 2))",
            "(spec eq (-> [Unknown Unknown] Unknown)) (def eq (_ffi :erlang == 2))",
            "(spec eq (-> [Unknown Unknown] Unknown)) (def eq (_ffi :erlang :== -1))"
          ] do
        assert_error(source, "forma _ffi inválida")
      end
    end

    test "spec antes do def aceita linhas em branco" do
      env = checked!("(spec identity (-> [Int] Int))\n\n(def identity (fn [x] x))")
      assert %{arity: 1, signature: %{args: [:Int], result: :Int}} = Env.get_var(env, :identity)
    end

    test "spec isolada guarda tipo sem declarar valor; def pode aparecer depois de outras formas" do
      signature = "(spec identity (-> [Int] Int))"
      definition = "(def identity (fn [x] x))"

      env = checked!(signature)
      assert %{args: [:Int], result: :Int} = Env.get_module_type(env, {:spec, :identity})
      assert is_nil(Env.get_var(env, :identity))

      env = checked!(signature <> " (def x 1) " <> definition)
      assert %{arity: 1, signature: %{args: [:Int], result: :Int}} = Env.get_var(env, :identity)
      assert_error(signature <> " identity " <> definition, "usado antes da definição")
      checked!(definition <> " " <> signature)
      checked!(signature <> " " <> signature <> " " <> definition)
    end

    test "spec de constante verifica a definição posterior" do
      env = checked!("(spec qty Int) (def unrelated 7) (def qty 42)")
      assert %{type: :Int} = Env.get_var(env, :qty)
      assert_error("(spec qty Int) (def qty \"x\")", "valor declarado tem tipo")
    end

    test "spec verifica aridade declarada, argumento conhecido e retorno conhecido" do
      valid = "(spec identity (-> [Int] Int)) (def identity (fn [x] x))"
      checked!(valid <> " (identity 1)")
      assert_error(valid <> " (identity \"bad\")", "argumento de identity")

      assert_error(
        "(spec identity (-> [Int] Int)) (def identity (fn [x y] x))",
        "quantidade de parâmetros não corresponde à spec"
      )

      assert_error(
        "(spec identity (-> [Int] Str)) (def identity (fn [x] x))",
        "retorno da função tem tipo"
      )
    end

    test "Unknown permite argumentos e retornos cujo tipo não é conhecido" do
      checked!("(spec f (-> [Unknown] Int)) (def f (fn [x] 1)) (f \"text\")")
      checked!("(spec f (-> [Int] Num)) (def f (fn [x] (+ x 1)))")
    end

    test "aliases devem ser declarados antes do uso e não podem colidir com nomes existentes" do
      env = checked!("(def-type Count Int) (spec f (-> [Count] Count)) (def f (fn [x] x))")
      assert :Int = Env.get_type(env, :Count)

      assert_error("(def-type A B) (def-type B Int)", "tipo não declarado: B")
      assert_error("(def-type Int Str)", "nome de tipo reservado")
      assert_error("(def x 1) (def-type x Int)", "coincide com variável")
      assert_error("(def-type x Int) (def x 1)", "coincide com tipo")
    end

    test "qualquer símbolo literal tem tipo específico sem perder compatibilidade com Symbol" do
      source =
        "(def-type State (U :ready :done)) " <>
          "(spec accepts (-> [State] Symbol)) (def accepts (fn [value] value))"

      checked!(source <> " (accepts :ready) (accepts :done)")
      assert_error(source <> " (accepts :other)", "argumento de accepts")

      checked!(
        "(spec accepts (-> [Symbol] Symbol)) (def accepts (fn [value] value)) (accepts :other)"
      )
    end

    test "alias genérico declara parâmetros em forall e exige aplicação completa" do
      env =
        checked!(
          "(def-type Pair (forall [T U] [T U])) (def-type IntText (Pair Int Str)) " <>
            "(def-type Box (forall [T] {:value T})) (def-type IntBox (Box Int))"
        )

      assert {:Tuple, [:Int, :Str]} = Env.get_type(env, :IntText)
      assert {:Map, %{value: :Int}} = Env.get_type(env, :IntBox)

      assert_error("(def-type Pair (forall [T U] [T U])) (def-type Bad (Pair Int))", "espera 2")
      assert_error("(def-type Pair (forall [T U] [T U])) (def-type Bad Pair)", "exige argumentos")
      assert_error("(def-type Pair (forall [T T] [T T]))", "tipo já declarado: T")
    end
  end

  describe "assinaturas genéricas e substituição de specs" do
    test "spec genérica com tipos parametrizados aninhados" do
      source = """
      (def-type Box (forall [T] {:value T}))
      (spec make-box (forall [A] (-> [A] (Box A))))
      (def make-box (fn [x] {:value x}))
      (make-box 10)
      """

      assert {:ok, _module, env} = check(source)
      assert is_map(env.vars)
    end

    test "spec repetida substitui a anterior" do
      assert {:ok, ["ok"], _} =
               Pipeline.run("""
               (spec f (-> [Int] Int))
               (spec f (-> [Str] Str))
               (def f (fn [x] x))
               (f "ok")
               """)
    end
  end
end
