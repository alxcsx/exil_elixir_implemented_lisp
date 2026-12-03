defmodule PipelineTest do
  use ExUnit.Case, async: true

  alias Core.AST.{Identifier, List, Literal, Module, Tuple}
  alias Core.Env

  test "exibe valores de função sem mostrar a representação interna" do
    assert {:ok, results, _} = Pipeline.run("(def auto (fn [f] (f f))) (auto (fn [x] x))")
    assert REPL.format_output(results) == "[#Função<(-> [A] A)>]"
  end

  test "macros reportam erros na chamada e rejeitam resultados inválidos" do
    for {source, expected} <- [
          {"(def-macro falha [] (panic \"problema\"))\n(falha)", "problema"},
          {"(def-macro ruim [] (_unsafe_ffi :erlang :self 0))\n(ruim)", "não é AST"},
          {"(def-macro ruim [] (quote (absurd 1)))\n(ruim)", "absurd"}
        ] do
      assert {:error, message} = Pipeline.run(source)
      assert message =~ expected
      assert message =~ "linha 2"
      assert message =~ "expansão de"
    end

    assert {:error, message} = Pipeline.run("(switch 1 (case [Str s] s))")
    assert message =~ "switch"
    assert message =~ "Int"
  end

  test "fronteiras FFI verificam resultados e callbacks" do
    assert {:ok, [3], _} = Pipeline.run("((_ffi :erlang :+ 2) 1 2)")

    assert {:error, message} = Pipeline.run("(+ ((_ffi :erlang :+ 2) 1 2) 1)")
    assert message =~ "tem tipo Unknown"

    assert {:error, message} =
             Pipeline.run(
               ~S|(spec tamanho (-> [Str] Str)) (def tamanho (_ffi :erlang :byte_size 1)) (tamanho "abc")|
             )

    assert message =~ "fronteira" and message =~ "tamanho" and message =~ "Str" and message =~ "3"

    assert {:ok, [[2, 3, 4]], _} =
             Pipeline.run("""
             (import List)
             (spec map-list (-> [(-> [Int] Int) (List Int)] (List Int)))
             (def map-list (_ffi :lists :map 2))
             (map-list (fn [x] (+ x 1)) (list 1 2 3))
             """)

    assert {:error, message} =
             Pipeline.run("""
             (import List)
             (spec map-list (-> [(-> [Int] Int) (List Str)] (List Int)))
             (def map-list (_ffi :lists :map 2))
             (map-list (fn [x] (+ x 1)) (list "ruim"))
             """)

    assert message =~ "fronteira" and message =~ "Int" and message =~ "ruim"
  end

  test "funções em estruturas retornadas pela FFI conservam a fronteira" do
    assert {:ok, [5], _} =
             Pipeline.run("""
             (spec cap (-> [Symbol Symbol Int] (U (-> [Int] Int) Int)))
             (def cap (_ffi :Elixir.Function :capture 3))
             (def f (cap :erlang :abs 1))
             (if (is? f (-> [Int] Int)) (f -5) 0)
             """)

    assert {:ok, [6], _} =
             Pipeline.run("""
             (spec hd (forall [A] (-> [(List A)] A)))
             (def hd (_ffi :erlang :hd 1))
             (spec dup-fn (-> [Int (-> [Int] Int)] (List (-> [Int] Int))))
             (def dup-fn (_ffi :lists :duplicate 2))
             (let [fs (dup-fn 1 (fn [x] (+ x 1)))] ((hd fs) 5))
             """)

    assert {:ok, [6], _} =
             Pipeline.run("""
             (spec pair (-> [Int (-> [Int] Int)] [(-> [Int] Int) (-> [Int] Int)]))
             (def pair (_ffi :erlang :make_tuple 2))
             (spec first (-> [Int [(-> [Int] Int) (-> [Int] Int)]] (-> [Int] Int)))
             (def first (_ffi :erlang :element 2))
             (def f (first 1 (pair 2 (fn [x] (+ x 1)))))
             (f 5)
             """)

    assert {:ok, [6], _} =
             Pipeline.run("""
             (import List)
             (spec make-map (-> [(List [:f (-> [Int] Int)])] {:f (-> [Int] Int)}))
             (def make-map (_ffi :maps :from_list 1))
             (spec get-f (-> [Symbol {:f (-> [Int] Int)}] (-> [Int] Int)))
             (def get-f (_ffi :maps :get 2))
             (spec inc (-> [Int] Int))
             (def inc (fn [x] (+ x 1)))
             (def f (get-f :f (make-map (list [:f inc]))))
             (f 5)
             """)

    assert {:error, message} = Pipeline.run_file("samples/errors/ffi_nested_function.exl")
    assert message =~ "erro de fronteira em cap: esperado Str, recebido 5"
  end

  test "_ffi é uma forma do núcleo com contrato de fronteira" do
    assert [
             %List{
               elements: [
                 %Identifier{name: :def},
                 _,
                 %List{elements: [%Identifier{name: :_ffi} | _]}
               ]
             }
           ] =
             main_body("(def size (_ffi :erlang :byte_size 1))")

    assert {:error, message} =
             Pipeline.run(
               "(spec size (-> [Str] Str)) (def size (_ffi :erlang :byte_size 1)) (size \"abc\")"
             )

    assert message =~ "fronteira"
  end

  test "_unsafe_ffi confia na spec e mantém Unknown quando não há spec" do
    assert {:ok, [3], _} =
             Pipeline.run("""
             (def-macro bytes [] ((_unsafe_ffi :erlang :byte_size 1) "abc"))
             (bytes)
             """)

    assert {:ok, [3], _} =
             Pipeline.run("""
             (spec tamanho (-> [Str] Str))
             (def tamanho (_unsafe_ffi :erlang :byte_size 1))
             (tamanho "abc")
             """)

    assert {:error, message} =
             Pipeline.run("""
             (def tamanho (_unsafe_ffi :erlang :byte_size 1))
             (+ (tamanho "abc") 1)
             """)

    assert message =~ "argumento de + tem tipo Unknown"
  end

  test "macro chama _ffi de topo e verifica argumentos e retorno durante a expansão" do
    assert {:ok, [4], _} =
             Pipeline.run("""
             (spec tamanho (-> [Str] Int))
             (def tamanho (_ffi :erlang :byte_size 1))
             (def-macro bytes [] (tamanho "abc"))
             (+ (bytes) 1)
             """)

    for {argumento, retorno} <- [{~s|(falso "abc")|, "Int"}, {~s("abc"), "Str"}] do
      assert {:error, message} =
               Pipeline.run("""
               (spec falso (-> [Str] Str))
               (def falso (_unsafe_ffi :erlang :byte_size 1))
               (spec tamanho (-> [Str] #{retorno}))
               (def tamanho (_ffi :erlang :byte_size 1))
               (def-macro bytes [] (tamanho #{argumento}))
               (bytes)
               """)

      assert message =~ "erro de fronteira em tamanho: esperado Str, recebido 3"
      assert message =~ "na expansão de bytes"
    end
  end

  test "a macro pode emitir _ffi e chamar uma função _ffi do seu próprio módulo" do
    assert {:ok, [_, 3], _} =
             Pipeline.run("""
             (def-module auxiliares
               (def-macro declarar []
                 (quote (def tamanho (_ffi :erlang :byte_size 1))))
               (spec tamanho (-> [Str] Int))
               (declarar)
               (def-macro bytes [] (tamanho "abc")))
             (import auxiliares as aux)
             (aux/bytes)
             """)
  end

  test "as duas formas FFI são aceitas em macros e o resultado sem spec exige estreitamento" do
    for ffi <- [:_ffi, :_unsafe_ffi] do
      assert {:ok, [4], _} =
               Pipeline.run("""
               (def somar-um (fn [n] (+ n 1)))
               (def-macro bytes []
                 (let [n ((#{ffi} :erlang :byte_size 1) "abc")]
                   (if (is? n Int) (somar-um n) 0)))
               (bytes)
               """)

      assert {:error, message} =
               Pipeline.run("""
               (def-macro bytes []
                 (+ ((#{ffi} :erlang :byte_size 1) "abc") 1))
               """)

      assert message =~ "argumento de + tem tipo Unknown"
      assert message =~ "no corpo de bytes"
    end
  end

  test "corpos de macro resolvem imports e conferem nome e aridade" do
    assert {:ok, [_, _, 2], _} =
             Pipeline.run("""
             (def-module util (def inc (fn [n] (+ n 1))))
             (def-module macros
               (import util as u)
               (def-macro passo [] (u/inc 1)))
             (import macros as m)
             (m/passo)
             """)

    for {body, expected} <- [
          {"(inexistente 1)", "identificador não declarado: inexistente"},
          {"(+ 1)", "+ espera 2 argumento(s)"}
        ] do
      assert {:error, message} = Pipeline.run("(def-macro ruim [] #{body})")
      assert message =~ expected
      assert message =~ "no corpo de ruim"
    end
  end

  test "panic recebe Str como função comum e absurd continua exigindo prova estática" do
    assert {:error, "mensagem"} =
             Pipeline.run(~S|(let [mensagem "mensagem"] (panic mensagem))|)

    assert {:error, message} =
             Pipeline.run(~S|(spec x Unknown) (def x 1) (switch x (case [Int n] n))|)

    assert message =~ "as exige Int, recebeu Unknown"
    assert message =~ "na expansão de switch"
  end

  test "aridade FFI e limites de specs polimórficas" do
    assert {:ok, [3], _} =
             Pipeline.run("""
             (spec soma (-> [Unknown Unknown] Unknown)) (def soma (_ffi :erlang :+ 2))
             (def x (if :true soma 1))
             (switch x (case [(-> [Unknown Unknown] Unknown) f] (f 1 2)) (case [Int n] n))
             """)

    assert {:error, message} = Pipeline.run(~S|
    (import List)
    (spec apply-int (forall [(A Int)] (-> [(List A)] Int)))
    (def apply-int (fn [xs] 1))
    (def bad (fn [x] (apply-int x)))
    (bad (list "not-int"))|)
    assert message =~ "(List Int)"

    assert {:ok, [{1, "x"}], _} = Pipeline.run(~S|
    (spec id (& (forall [(A Int)] (-> [A] A)) (forall [(B Str)] (-> [B] B))))
    (def id (fn [x] x))
    [(id 1) (id "x")]|)
  end

  test "amostra de tipos executa" do
    assert {:ok, [_], _} = Pipeline.run_file("samples/types.exl")
  end

  test "importar módulos externos não adiciona valores ao resultado" do
    assert {:ok, [42], _} =
             Pipeline.run("(import Extra) (import List) (import Reflection) 42")

    assert {:error, msg} = Pipeline.run("Switch/expand")
    assert msg =~ "identificador não declarado: Switch/expand"
  end

  test "runs a file with loose expressions end to end" do
    assert {:ok, _results, _env} = Pipeline.run("(def a 1)\n(+ a 2)")
  end

  test "runs a file with def-module end to end" do
    assert {:ok, _results, _env} = Pipeline.run("(def-module foo (def a 1))")
  end

  test "env accumulates module definitions and imports resolve across modules" do
    assert {:ok, _results, env} =
             Pipeline.run("(def-module helpers (def-macro identity [x] x))")

    assert %{name: :identity} = Env.get_macro(env, :identity)

    assert {:ok, _results, env} =
             Pipeline.run("(def-module main (import helpers))", env: env)

    assert Env.has_macro?(env, :identity)
  end

  test "imports are scoped to each module" do
    assert {:ok, _results, _env} =
             Pipeline.run("""
             (def-module shared (def sum (fn [x] x)))
             (def-module a (import shared) (def x (sum 1)))
             (def-module b (import shared as s) (def y (s/sum 2)))
             """)

    assert {:error, message} =
             Pipeline.run("""
             (def-module shared (def sum (fn [x] x)))
             (def-module a (import shared))
             (def-module b (def y (sum 2)))
             """)

    assert message =~ "identificador não declarado"

    assert {:error, message} =
             Pipeline.run("""
             (def-module shared (def sum (fn [x] x)))
             (def-module a (import shared as s))
             (def-module b (def y (s/sum 2)))
             """)

    assert message =~ "identificador não declarado"
  end

  test "module defs resolve only via import" do
    assert {:ok, _results, env} =
             Pipeline.run("(def-module helpers (def inc (fn [x] (+ x 1))))")

    assert {:ok, _results, _env} =
             Pipeline.run(
               "(def-module main (import helpers) (+ (inc 1) 1))",
               env: env
             )
  end

  test "import as resolves prefixed calls" do
    assert {:ok, _results, env} =
             Pipeline.run("(def-module stdlib (def print (fn [x] x)))")

    assert {:ok, _results, _env} =
             Pipeline.run(
               "(def-module main (import stdlib as std) (std/print \"hi\"))",
               env: env
             )
  end

  test "modules are compiled in dependency order" do
    assert {:ok, _results, _env} =
             Pipeline.run("""
             (def-module main (import helpers) (def x (inc 1)))
             (def-module helpers (def inc (fn [n] (+ n 1))))
             """)
  end

  test "circular module dependencies are an error" do
    assert {:error, message} =
             Pipeline.run("""
             (def-module A (import B) (def x 1))
             (def-module B (import A) (def y 1))
             """)

    assert message =~ "dependência circular"
  end

  test "run_file derives the module name from the path" do
    dir = Path.join(System.tmp_dir!(), "tl_run_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    File.write!(Path.join(dir, ".exil"), "")
    path = Path.join(dir, "math_utils.exl")
    File.write!(path, "(def base 1)\n(def-module Vec (def sum (fn [x] x)))")
    on_exit(fn -> File.rm_rf!(dir) end)

    assert {:ok, _results, env} = Pipeline.run_file(path)
    assert Env.get_def(env, :base)
  end

  test "errors carry the source file from the env" do
    dir = Path.join(System.tmp_dir!(), "tl_err_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    File.write!(Path.join(dir, ".exil"), "")
    path = Path.join(dir, "bad.exl")
    File.write!(path, "unknown\n")
    on_exit(fn -> File.rm_rf!(dir) end)

    assert {:error, message} = Pipeline.run_file(path)
    assert message =~ "bad.exl"
  end

  test "run_file resolves relative imports across directories" do
    dir = Path.join(System.tmp_dir!(), "tl_rel_#{System.unique_integer([:positive])}")
    File.mkdir_p!(Path.join(dir, "app"))
    File.mkdir_p!(Path.join(dir, "shared"))
    File.write!(Path.join(dir, ".exil"), "")

    File.write!(
      Path.join(dir, "app/main.exls"),
      "(import \"../shared/vec.exl\")\n(def out (sum 1))"
    )

    File.write!(Path.join(dir, "shared/vec.exl"), "(def sum (fn [x] (+ x 1)))")
    on_exit(fn -> File.rm_rf!(dir) end)

    assert {:ok, _results, env} = Pipeline.run_file(Path.join(dir, "app/main.exls"))
    assert Env.get_def(env, :out)
  end

  test "run_file on a script compiles script dependencies" do
    dir = Path.join(System.tmp_dir!(), "tl_scr_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    File.write!(Path.join(dir, "main.exls"), "(import \"./util.exls\")\n(def out (helper 1))")
    File.write!(Path.join(dir, "util.exls"), "(def helper (fn [x] (+ x 1)))")
    on_exit(fn -> File.rm_rf!(dir) end)

    assert {:ok, _results, env} = Pipeline.run_file(Path.join(dir, "main.exls"))
    assert Env.get_def(env, :out)
  end

  defp build!(code) do
    {:ok, forms} = Parser.parse(code)
    {:ok, modules} = Midfield.Modules.Identify.identify_modules(forms)
    base = Core.Env.new()

    Enum.map(modules, fn module ->
      env = %{Core.Env.new(base) | current_module: module.name}
      {:ok, expanded, _env} = Midfield.Macros.MacroExpander.run(module, env)
      {:ok, desugared} = Midfield.Desugar.Desugar.run(expanded)
      desugared
    end)
  end

  defp main_body(code) do
    assert [%Module{name: :__main__, body: body}] = build!(code)
    body
  end

  test "special forms stay raw lists end to end" do
    assert [
             %List{
               elements: [%Identifier{name: :def}, %Identifier{name: :a}, %Literal{value: 1}]
             }
           ] = main_body("(def a 1)")
  end

  test "quote bodies are compiled into AST constructors by the macro expander" do
    assert [
             %List{
               elements: [
                 %List{elements: [%Identifier{name: :_unsafe_ffi} | _]} | _
               ]
             }
           ] = main_body("(quote (def a 1))")

    assert {:ok, [quoted_def], _} = Pipeline.run("(quote (def a 1))")

    assert %List{elements: [%Identifier{name: :def}, %Identifier{name: :a}, %Literal{value: 1}]} =
             quoted_def
  end

  test "quote evaluates at runtime to first-class AST data structures" do
    assert {:ok, [%Identifier{name: :hello}], _} = Pipeline.run("(quote hello)")
    assert {:ok, [%Literal{type: :Int, value: 42}], _} = Pipeline.run("(quote 42)")

    assert {:ok, [%Tuple{elements: [%Literal{value: 1}, %Literal{value: 2}]}], _} =
             Pipeline.run("(quote [1 2])")

    code = """
    (def code (quote (+ 10 20)))
    code
    """

    assert {:ok,
            [%List{elements: [%Identifier{name: :+}, %Literal{value: 10}, %Literal{value: 20}]}],
            _} =
             Pipeline.run(code)
  end

  test "def-macro forms are pruned by the expander and never reach the output" do
    assert [%Module{name: :__main__, body: [def_form]}] =
             build!("(def-macro identity [x] x)\n(def a 1)")

    assert %List{elements: [%Identifier{name: :def} | _]} = def_form
  end

  test "def-macro with parenthesis syntax raises error" do
    assert {:error, message} = Pipeline.run("(def-macro identity (x) x)")
    assert message =~ "sintaxe inválida para def-macro"
  end

  test "no :__main__ module when the file has only def-module forms" do
    assert [%Module{name: :foo}, %Module{name: :bar}] =
             build!("(def-module foo (def a 1))(def-module bar (def b 2))")
  end

  test "def-module splits into modules, loose expressions go to :__main__" do
    assert [
             %Module{
               name: :foo,
               body: [
                 %List{elements: [%Identifier{name: :def} | _]},
                 %List{elements: [%Identifier{name: :+} | _]}
               ]
             },
             %Module{name: :__main__, body: [%List{elements: [%Identifier{name: :bar}]}]}
           ] =
             build!("""
             (def-module foo
               (def a 1)
               (+ 1 2))
             (bar)
             """)
  end

  describe "REPL-style sequential imports" do
    test "imports persist across consecutive evaluations with as" do
      env = Pipeline.base_env()
      assert {:ok, _results, env} = Pipeline.run("(import Ast as ast)", env: env)
      assert {:ok, [res], env} = Pipeline.run("(ast/id :val)", env: env)
      assert %Core.AST.Identifier{name: :val} = res

      assert {:ok, [res2], _env} = Pipeline.run("(ast/int 42)", env: env)
      assert %Core.AST.Literal{type: :Int, value: 42} = res2
    end

    test "unqualified import persists across consecutive evaluations" do
      env = Pipeline.base_env()
      assert {:ok, _results, env} = Pipeline.run("(import Ast)", env: env)
      assert {:ok, [res], _env} = Pipeline.run("(id :val3)", env: env)
      assert %Core.AST.Identifier{name: :val3} = res
    end
  end

  describe "Runtime reflection and subtyping (<:, get-type, instance-of?)" do
    test "type-of materializa a anotação em vez de avaliar um valor" do
      assert {:ok, [{:Union, [:Int, :Str]}], _} =
               Pipeline.run("(type-of (U Int Str))")

      assert {:ok, [true], _} =
               Pipeline.run("(import Reflection) (<: (get-type 42) (type-of Num))")

      assert {:error, "tipo desconhecido" <> _} = Pipeline.run("(type-of 42)")
    end

    test "get-type returns canonical runtime types" do
      assert {:ok, [:Int], _} = Pipeline.run("(import Reflection) (get-type 42)")
      assert {:ok, [:Float], _} = Pipeline.run("(import Reflection) (get-type 3.14)")
      assert {:ok, [:Str], _} = Pipeline.run("(import Reflection) (get-type \"hello\")")

      assert {:ok, [{:Symbol, :status}], _} =
               Pipeline.run("(import Reflection) (get-type :status)")

      assert {:ok, [{:Tuple, [:Int, :Int]}], _} =
               Pipeline.run("(import Reflection) (get-type [1 2])")

      assert {:ok, [{:List, :Int}], _} =
               Pipeline.run("(import Reflection) (import List) (get-type (list 1 2 3))")

      assert {:ok, [{:Map, %{a: :Int, b: :Str}}], _} =
               Pipeline.run("(import Reflection) (get-type {:a 1 :b \"hi\"})")
    end

    test "dynamic <: evaluates at runtime" do
      assert {:ok, [true], _} = Pipeline.run("(import Reflection) (<: (get-type 42) Int)")

      assert {:ok, [false], _} =
               Pipeline.run("(import Reflection) (<: (get-type \"hello\") Int)")

      assert {:ok, [true], _} = Pipeline.run("(import Reflection) (<: (get-type 42) Num)")

      assert {:ok, [true], _} =
               Pipeline.run("(import Reflection) (<: (get-type 42) (get-type 100))")

      assert {:ok, [false], _} =
               Pipeline.run("(import Reflection) (<: (get-type 42) (get-type \"hello\"))")
    end

    test "instance-of? macro with primitives and union types" do
      assert {:ok, [true], _} = Pipeline.run("(import Reflection) (instance-of? 42 Int)")

      assert {:ok, [false], _} =
               Pipeline.run("(import Reflection) (instance-of? \"hello\" Int)")

      assert {:ok, [true], _} = Pipeline.run("(import Reflection) (instance-of? 42 Num)")
      assert {:ok, [true], _} = Pipeline.run("(import Reflection) (instance-of? 3.14 Num)")

      assert {:ok, [false], _} =
               Pipeline.run("(import Reflection) (instance-of? \"hello\" Num)")
    end

    test "instance-of? with custom records and structural subtyping" do
      code = """
      (import Reflection)
      (import List)
      (def-type Plane {:id Int :model Str})
      (def p {:id 1 :model "737" :airline "Gol"})
      (def incomplete {:model "737"})
      (list (instance-of? p Plane) (instance-of? incomplete Plane))
      """

      assert {:ok, [[true, false]], _} = Pipeline.run(code)
    end

    test "instance-of? with generic def-type" do
      code = """
      (import Reflection)
      (import List)
      (def-type Box (forall [T] {:val T}))
      (def b {:val 42})
      (list (instance-of? b (Box Int)) (instance-of? b (Box Str)))
      """

      assert {:ok, [[true, false]], _} = Pipeline.run(code)
    end

    test "instance-of? inside functions and conditionals" do
      code = """
      (import Reflection)
      (import List)
      (def classify (fn [x]
        (if (instance-of? x Int) :is_int
        (if (instance-of? x Str) :is_str :other))))
      (list (classify 10) (classify "hello") (classify :foo))
      """

      assert {:ok, [[:is_int, :is_str, :other]], _} = Pipeline.run(code)
    end
  end

  describe "switch" do
    test "desestrutura o resultado de um teste de tipo e rejeita padrões incompatíveis" do
      assert {:ok, [{42, "texto"}], _} =
               Pipeline.run("""
               (switch (as [42 {:value "texto" :ignored 0}] Unknown)
                 (case [[Int {:value Str :ignored Int}] [n {:value text :ignored _}]] [n text])
                 (else :other))
               """)

      assert {:error, message} =
               Pipeline.run("(switch 42 (case [Int [n]] n) (else 0))")

      assert message =~ "padrão de let exige"
    end

    test "avalia o discriminante uma vez e retorna a última expressão do ramo" do
      key = :"switch_once_#{System.unique_integer([:positive])}"
      Process.put(key, 0)
      on_exit(fn -> Process.delete(key) end)

      source =
        "(import Reflection) " <>
          "(spec change (-> [Symbol Int] (U Int Str))) " <>
          "(def change (_ffi :erlang :put 2)) " <>
          "(switch (change :#{key} 1) " <>
          "(case [Int n] (get-type n) n) (case [Str s] s))"

      assert {:ok, [0], _} = Pipeline.run(source)
      assert Process.get(key) == 1
    end

    test "switch escolhe o primeiro ramo compatível" do
      source = "(def x (if :true {:a 1 :b \"x\"} {:a 2})) "

      assert {:ok, [:wide], _} =
               Pipeline.run(
                 source <>
                   "(switch x (case [{:a Int} wide] :wide) " <>
                   "(case [{:a Int :b Str} narrow] :narrow))"
               )

      assert {:ok, [:first], _} =
               Pipeline.run(
                 source <>
                   "(switch x (case [{:a Int} first] :first) (case [{:b Str} second] :second))"
               )
    end

    test "nomes do usuário e chamadas aninhadas não são capturados" do
      source = ~S| (let [switch-value 40]
        (switch (if :true 2 "x")
          (case [Int x] (switch x (case [Int y] (+ switch-value y))))
          (case [Str s] 0))) |
      assert {:ok, [42], _} = Pipeline.run(source)
    end

    test "assert estreita e produz a mensagem quando falha" do
      source = ~S| (import Extra) (def f (fn [x] (assert (is? x Int) "quero int") (+ x 1))) |
      assert {:ok, [2], _} = Pipeline.run(source <> " (f 1)")
      assert {:error, "quero int"} = Pipeline.run(source <> ~S| (f "x") |)
    end

    test "get-type preserva a assinatura verificada e FFIs recebem a função Elixir" do
      source = "(import Reflection) (spec id (-> [Int] Int)) (def id (fn [x] x)) "

      assert {:ok, [{:Fn, [:Int], :Int}], _} = Pipeline.run(source <> "(get-type id)")

      assert {:ok, [true], _} =
               Pipeline.run(
                 source <>
                   "(spec funcao? (-> [(-> [Int] Int)] Bool)) (def funcao? (_ffi :erlang :is_function 1)) (funcao? id)"
               )
    end

    test "switch da lista vazia usa primeiro ramo quando tipos são incomparáveis" do
      source = """
      (import List)
      (spec ints (-> [] (List Int))) (def ints (fn [] (list)))
      (spec strs (-> [] (List Str))) (def strs (fn [] (list)))
      (def xs (if :true (ints) (strs)))
      (switch xs (case [(List Str) s] :str) (case [(List Int) i] :int))
      """

      assert {:ok, [:str], _} = Pipeline.run(source)
    end

    test "switch infere parâmetro, aponta caso faltando, rejeita Unknown sem else e aceita função no topo e aninhada" do
      inferred = "(def visit (fn [x] (switch x (case [Int n] n) (case [Str s] 0))))"
      assert {:ok, [{42, 0}], _} = Pipeline.run(inferred <> ~S| [(visit 42) (visit "a")]|)
      assert {:error, bad_arg} = Pipeline.run(inferred <> " (visit :nil)")
      assert bad_arg =~ "esperado (U Int Str)"

      missing = """
      (spec v (-> [(U Int Str :nil)] Int))
      (def v (fn [x] (switch x (case [Int n] n) (case [Str s] 0))))
      """

      assert {:error, missing_msg} = Pipeline.run(missing)
      assert missing_msg =~ "tipos restantes: :nil"

      assert {:error, unknown_msg} =
               Pipeline.run("(spec u Unknown) (def u 1) (switch u (case [Int n] n))")

      assert unknown_msg =~ "as exige Int, recebeu Unknown"

      assert {:ok, [1], _} =
               Pipeline.run("""
               (spec f (-> [(-> [Unknown] Unknown)] Unknown))
               (def f (fn [g] (switch g (case [(-> [Int] Int) h] (h 1)))))
               (f (fn [x] x))
               """)

      assert {:ok, [1], _} =
               Pipeline.run("""
               (spec f (-> [{:cb (-> [Unknown] Unknown)}] Unknown))
               (def f (fn [m] (switch m (case [{:cb (-> [Int] Int)} {:cb h}] (h 1)))))
               (f {:cb (fn [x] x)})
               """)

      assert {:error, malformed} = Pipeline.run("(switch 1 (case Int n n))")
      assert malformed =~ "ramo de switch exige case, [tipo padrão] e corpo"
    end
  end

  describe "defn macro in Prelude" do
    test "defines functions with single expression body" do
      code = """
      (defn add [x y] (+ x y))
      (add 10 32)
      """

      assert {:ok, [42], _} = Pipeline.run(code)
    end

    test "defines functions with multiple expressions in body" do
      code = """
      (defn calculate [x]
        (+ x 1)
        (let [y (+ x 10)]
          (* y 2)))
      (calculate 5)
      """

      assert {:ok, [30], _} = Pipeline.run(code)
    end

    test "supports variadic parameters in defn" do
      code = """
      (defn collect [head | tail] [head tail])
      (collect 1 2 3)
      """

      assert {:ok, [{1, [2, 3]}], _} = Pipeline.run(code)
    end

    test "supports recursive functions in defn" do
      code = """
      (defn fact [n]
        (if (<= n 1) 1 (* n (fact (- n 1)))))
      (fact 5)
      """

      assert {:ok, [120], _} = Pipeline.run(code)
    end

    test "integrates with spec definitions" do
      code = """
      (spec double (-> [Int] Num))
      (defn double [x] (+ x x))
      (double 21)
      """

      assert {:ok, [42], _} = Pipeline.run(code)
    end

    test "not defined via defn inside Extra works as expected" do
      assert {:ok, [false], _} = Pipeline.run("(import Extra) (not :true)")
      assert {:ok, [true], _} = Pipeline.run("(import Extra) (not :false)")
      assert {:ok, [false], _} = Pipeline.run("(import Extra) (not 1)")
      assert {:ok, [false], _} = Pipeline.run("(import Extra) (not \"hello\")")
    end
  end

  describe "Prelude operators and functions" do
    test "comparison operators !=, >, <=, >=" do
      code = """
      (import List)
      (list
        (!= 1 2)
        (!= 2 2)
        (> 5 3)
        (> 3 5)
        (<= 3 3)
        (<= 3 4)
        (<= 4 3)
        (>= 5 5)
        (>= 6 5)
        (>= 4 5)
      )
      """

      assert {:ok, [[true, false, true, false, true, true, false, true, true, false]], _} =
               Pipeline.run(code)
    end

    test "structural equality on nested structures" do
      code = """
      (import List)
      (list
        (== [1 {:a [2 3]}] [1 {:a [2 3]}])
        (== [1 {:a [2 3]}] [1 {:a [2 4]}])
        (== :nil :false)
      )
      """

      assert {:ok, [[true, false, false]], _} = Pipeline.run(code)
    end
  end
end
