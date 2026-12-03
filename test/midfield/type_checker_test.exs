defmodule Midfield.TypeCheckerTest do
  use ExUnit.Case, async: true

  alias Core.AST
  alias Core.Env
  alias Midfield.{Desugar, MacroExpander, TypeChecker}

  defp check(source) do
    {:ok, forms} = Parser.parse(source)

    prelude = %{Pipeline.base_env() | current_module: :__main__}
    module_env = Env.new(prelude)

    with {:ok, expanded, env} <-
           MacroExpander.run(%AST.Module{name: :__main__, body: forms}, module_env),
         {:ok, desugared} <- Desugar.run(expanded) do
      TypeChecker.run(desugared, env)
    end
  end

  defp checked!(source) do
    assert {:ok, %AST.Module{}, env} = check(source)
    env
  end

  defp assert_error(source, expected) do
    assert {:error, message} = check(source)
    assert message =~ expected
    message
  end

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

  describe "testes de tipos e exaustividade" do
    test "estreita os dois ramos e permite absurd após cobrir a união" do
      checked!(~S|(spec f (-> [(U Int Str)] Int))
      (def f (fn [x] (if (is? x Int) (+ x 1) (if (is? x Str) 0 (absurd x)))))|)

      assert_error(
        ~S|(spec f (-> [(U Int Str)] Int)) (def f (fn [x] (if (is? x Int) 1 (absurd x))))|,
        "Str"
      )

      assert_error(
        ~S|(spec f (-> [Unknown] Int)) (def f (fn [x] (if (is? x Int) 1 (absurd x))))|,
        "Unknown"
      )
    end

    test "respeita sombreamento e rejeita tipos não testáveis" do
      checked!(
        ~S|(spec f (-> [(U Int Str)] Int)) (def f (fn [x] (if (is? x Int) (let [x "texto"] 1) 0)))|
      )

      assert_error("(is? 1 Unknown)", "não testável")
      assert_error("(is? 1 (List Unknown))", "não testável")
      assert_error("(panic 1)", "argumento de panic tem tipo Int, esperado Str")
    end

    test "função testada por aridade não ganha argumentos arbitrários" do
      checked!(~S|(spec f (-> [Unknown] Int)) (def f (fn [x] (if (is? x (-> [Int] Str)) 1 0)))|)

      assert_error(
        ~S|(spec f (-> [Unknown] Unknown)) (def f (fn [x] (if (is? x (-> [Int] Str)) (x 1) 0)))|,
        "esperado Never"
      )
    end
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
      env = checked!("(def empty (list)) (def ints (list 1 2 3)) (def mixed (list 1 \"a\" 2))")

      assert %{type: {:List, :Never}} = Env.get_var(env, :empty)
      assert %{type: {:List, :Int}} = Env.get_var(env, :ints)
      assert %{type: {:List, {:Union, [:Int, :Str]}}} = Env.get_var(env, :mixed)
    end

    test "assinatura de lista aceita os tipos declarados e rejeita outro elemento" do
      prefix = "(spec consume (-> [(List (U Int Str))] Int)) (def consume (fn [xs] 1))"
      checked!(prefix <> " (consume (list 1 \"a\"))")

      int_only = "(spec consume (-> [(List Int)] Int)) (def consume (fn [xs] 1))"
      checked!(int_only <> " (consume (list))")
      assert_error(int_only <> " (consume (list 1 \"a\"))", "argumento de consume")
    end
  end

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

  describe "união, interseção e tipos estruturais" do
    test "type-case refina os ramos e aponta os tipos ausentes" do
      source = "(def x (if :true 1 \"a\")) "
      env = checked!(source <> "(def result (type-case x (case Int n (+ n 1)) (case Str s s)))")
      assert %{type: {:Union, [:Int, :Str]}} = Env.get_var(env, :result)
      assert_error(source <> "(type-case x (case Int n n))", "Str")

      assert_error(
        source <> "(type-case x (case Int n n) (case Str s s)) n",
        "identificador não declarado: n"
      )
    end

    test "assert estreita nas expressões seguintes" do
      checked!(~S|(def f (fn [x] (assert (is? x Int) "quero int") (+ x 1)))|)
    end

    test "spec genérica infere variáveis de tipo e rejeita usos incompatíveis da mesma variável" do
      source = "(spec first (forall [T U] (-> [T U] T))) (def first (fn [a b] a))"
      env = checked!(source <> " (def n (first 1 \"x\")) (def s (first \"x\" 1))")
      assert %{type: :Int} = Env.get_var(env, :n)
      assert %{type: :Str} = Env.get_var(env, :s)

      same = "(spec same (forall T (-> [T T] T))) (def same (fn [a b] a))"
      assert_error(same <> " (same 1 \"x\")", "argumento de same")
    end

    test "união aceita cada alternativa, mas rejeita outro marcador ou tipo" do
      source =
        "(def-type Ok [:ok Int]) (def-type Failure [:error Str]) " <>
          "(def-type Result (U Ok Failure)) " <>
          "(spec accept (-> [Result] Int)) (def accept (fn [result] 1))"

      checked!(source <> " (accept [:ok 1]) (accept [:error \"bad\"])")
      assert_error(source <> " (accept [:other 1])", "argumento de accept")
      assert_error(source <> " (accept [:ok \"bad\"])", "argumento de accept")
    end

    test "interseção exige todos os campos, permite campos extras e verifica mapas aninhados" do
      source =
        "(def-type Seats {:seats Int}) (def-type Wings {:wings Float}) " <>
          "(def-type Plane (& Seats Wings)) " <>
          "(spec accept (-> [Plane] Int)) (def accept (fn [plane] 1))"

      checked!(source <> " (accept {:seats 4 :wings 2.0 :name \"A\"})")
      assert_error(source <> " (accept {:seats 4})", "argumento de accept")
      assert_error(source <> " (accept {:seats 4 :wings \"wrong\"})", "argumento de accept")

      nested =
        "(spec accept (-> [{:plane {:seats Int}}] Int)) " <>
          "(def accept (fn [item] 1))"

      checked!(nested <> " (accept {:plane {:seats 4 :wings 2.0}})")
      assert_error(nested <> " (accept {:plane {:wings 2.0}})", "argumento de accept")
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

  describe "verificação estática de subtipagem com <:" do
    test "compara tipos de mapas com largura e profundidade e reescreve para :true" do
      source = "(<: {:x {:a Int :b Int} :y {:m Int}} {:x {:a Int} :y {}})"

      assert {:ok, %Core.AST.Module{body: [%Core.AST.Literal{type: :Key, value: true}]}, _env} =
               check(source)
    end

    test "reescreve para :false quando não é subtipo" do
      source = "(<: {:x {:a Int} :y {}} {:x {:a Int :b Int} :y {:m Int}})"

      assert {:ok, %Core.AST.Module{body: [%Core.AST.Literal{type: :Key, value: false}]}, _env} =
               check(source)
    end

    test "compara tipos nomeados com def-type" do
      source =
        "(def-type Narrow {:value Str}) (def-type Wide {:value Str :other Int}) " <>
          "(<: Wide Narrow)"

      assert {:ok, %Core.AST.Module{body: [%Core.AST.Literal{type: :Key, value: true}]}, _env} =
               check(source)
    end

    test "rejeita aridade incorreta de <:" do
      assert_error("(<: Int)", "<: espera exatamente 2 argumentos")
      assert_error("(<: Int Str Unknown)", "<: espera exatamente 2 argumentos")
    end

    test "rejeita tipo não declarado em <:" do
      assert_error("(<: Invalido Int)", "tipo não declarado: Invalido")
    end

    test "função variádica chamada com aridade exata (zero argumentos no rest)" do
      source = """
      (def f (fn [a | rest] a))
      (f 42)
      """

      assert {:ok, _module, _env} = check(source)
    end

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

    test "sobrecarga estática com múltiplos candidatos escolhe o primeiro sem cast gradual" do
      source = """
      (spec f (-> [Int] Int))
      (spec-overload f (-> [Num] Num))
      (def f (fn [x] x))
      (spec g (-> [Int] Int))
      (def g (fn [x] (f x)))
      """

      assert {:ok, _module, _env} = check(source)
    end

    test "sombreamento posicional com Type/prev e prev em def, def-type e spec" do
      assert {:ok, [3], _} =
               Pipeline.run("""
               (def x 1)
               (def x (+ (Type/prev x) 2))
               x
               """)

      assert {:ok, [10], _} =
               Pipeline.run("""
               (def f (fn [n] (+ n 1)))
               (def f (fn [n] (+ ((prev f) n) 5)))
               (f 4)
               """)

      assert {:ok, [%{value: 42}], _} =
               Pipeline.run("""
               (def-type Box Int)
               (def-type Box {:value (Type/prev Box)})
               (spec id-box (-> [Box] Box))
               (def id-box (fn [b] b))
               (id-box {:value 42})
               """)

      assert_error("(def x (+ (Type/prev x) 1))", "sem definição anterior para x")
      assert_error("(def-type A (Type/prev A))", "sem definição anterior para A")
    end

    test "prev pode ser sombreado por vínculos do usuário enquanto Type/prev sempre funciona" do
      assert {:ok, [11], _} =
               Pipeline.run("""
               (def x 10)
               (def x (let [prev (fn [n] (+ n 1))] (prev (Type/prev x))))
               x
               """)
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

    test "referências adiantadas usam a spec vigente no primeiro def posterior" do
      assert {:ok, _module, _env} =
               check("""
               (spec call-g (-> [Int] Int))
               (def call-g (fn [n] (g n)))
               (spec g (-> [Int] Int))
               (def g (fn [n] (+ n 1)))
               (spec g (-> [Str] Str))
               (def g (fn [s] s))
               """)

      assert_error(
        """
        (spec call-g (-> [Str] Str))
        (def call-g (fn [s] (g s)))
        (spec g (-> [Int] Int))
        (def g (fn [n] (+ n 1)))
        (spec g (-> [Str] Str))
        (def g (fn [s] s))
        """,
        "argumento de g tem tipo Str, esperado Int"
      )
    end

    test "tipos recursivos aceitam definições contrativas, genéricas e formatam pelo nome" do
      env =
        checked!("""
        (def-type IntList (U :nil [Int IntList]))
        (def-type Tree (U :leaf {:value Int :left Tree :right Tree}))
        (def-type RecList (forall [A] (U :nil [A (RecList A)])))
        (spec head-or-nil (-> [IntList] (U Int :nil)))
        (def head-or-nil (fn [xs] :nil))
        (spec tree-ok (-> [Tree] Tree))
        (def tree-ok (fn [t] t))
        (spec rec-ok (-> [(RecList Int)] (RecList Int)))
        (def rec-ok (fn [xs] xs))
        """)

      int_list = Env.get_type(env, :IntList)
      assert {:Rec, {:IntList, _}, _} = int_list
      assert Core.Type.format(int_list) == "IntList"
    end

    test "tipos recursivos rejeitam definições não contrativas e parâmetros genéricos diferentes" do
      assert_error("(def-type Bad Bad)", "tipo recursivo não contrativo: Bad")
      assert_error("(def-type Bad (U Bad Str))", "tipo recursivo não contrativo: Bad")
      assert_error("(def-type Bad (& Bad Str))", "tipo recursivo não contrativo: Bad")

      assert_error(
        "(def-type Bad (forall [A] (U :nil [A (Bad Int)])))",
        "referência recursiva a Bad deve usar os mesmos parâmetros"
      )
    end

    test "def com :nil, formatação de :nil e inferência em spec de mapa" do
      assert {:ok, [nil], _} = Pipeline.run("(def x :nil) x")
      assert Core.Type.format({:Symbol, nil}) == ":nil"

      assert {:ok, [%{t: 1}], _} =
               Pipeline.run("(def f (fn [x] {:t x})) (spec y {:t Int}) (def y (f 1)) y")
    end

    test "is? e type-case aceitam união de tipos testáveis e rejeitam se algum membro não for testável" do
      assert {:ok, [{1, "a"}], _} =
               Pipeline.run("""
               (spec f (-> [(U Int Str Bool)] (U Int Str)))
               (def f (fn [x] (if (is? x (U Int Str)) x "a")))
               [(f 1) (f :true)]
               """)

      assert_error(
        """
        (spec f (-> [Dynamic] Int))
        (def f (fn [x] (if (is? x (U Int Unknown)) 1 0)))
        """,
        "tipo não testável"
      )
    end

    test "type-case e runtime_test? funcionam sobre IntList recursiva" do
      assert {:ok, [6], _} =
               Pipeline.run("""
               (def-type IntList (U :nil [Int IntList]))
               (spec fst (-> [Int [Int IntList]] Int))
               (def fst (_unsafe_ffi :erlang :element 2))
               (spec snd (-> [Int [Int IntList]] IntList))
               (def snd (_unsafe_ffi :erlang :element 2))
               (spec sum-list (-> [IntList] Int))
               (def sum-list
                 (fn [xs]
                   (type-case xs
                     (case :nil _ 0)
                     (case [Int IntList] pair
                       (+ (fst 1 pair) (sum-list (snd 2 pair)))))))
               (sum-list [1 [2 [3 :nil]]])
               """)

      assert {:ok, [false], _} =
               Pipeline.run("""
               (def-type IntList (U :nil [Int IntList]))
               (spec check-list (-> [Dynamic] Bool))
               (def check-list (fn [x] (is? x IntList)))
               (check-list [1 ["bad" :nil]])
               """)
    end

    test "cast gradual de Dynamic para tipo recursivo sem função funciona em execução e falha para tipo com ->" do
      assert {:ok, [42], _} =
               Pipeline.run("""
               (def-type IntList (U :nil [Int IntList]))
               (spec fst (-> [Int [Int IntList]] Int))
               (def fst (_unsafe_ffi :erlang :element 2))
               (spec take-list (-> [IntList] Int))
               (def take-list
                 (fn [xs]
                   (type-case xs
                     (case :nil _ 0)
                     (case [Int IntList] pair (fst 1 pair)))))
               (spec dyn (-> [] Dynamic))
               (def dyn (fn [] [42 :nil]))
               (take-list (dyn))
               """)

      assert {:error, _} =
               Pipeline.run("""
               (def-type IntList (U :nil [Int IntList]))
               (spec take-list (-> [IntList] Int))
               (def take-list (fn [xs] 0))
               (spec dyn (-> [] Dynamic))
               (def dyn (fn [] [1 ["bad" :nil]]))
               (take-list (dyn))
               """)

      assert_error(
        """
        (def-type RecFn (U :nil [(-> [Int] Int) RecFn]))
        (spec take-fn (-> [RecFn] Int))
        (def take-fn (fn [x] 0))
        (spec d Dynamic)
        (def d :nil)
        (take-fn d)
        """,
        "esperado RecFn"
      )
    end

    test "constraining variável de inferência contra união recursiva aceita :nil e rejeita Int" do
      assert {:ok, [%{head: 1, tail: nil}], _} =
               Pipeline.run("""
               (def-type L (U :nil {:head Int :tail L}))
               (def f (fn [x] {:head 1 :tail x}))
               (spec y L)
               (def y (f :nil))
               y
               """)

      assert_error(
        """
        (def-type L (U :nil {:head Int :tail L}))
        (def f (fn [x] {:head 1 :tail x}))
        (spec y L)
        (def y (f 5))
        """,
        "esperado L"
      )
    end
  end
end
