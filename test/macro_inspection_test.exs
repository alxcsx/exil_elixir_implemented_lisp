defmodule MacroInspectionTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureIO

  @macros """
  (def-macro second [value] (quote (+ (unquote value) 1)))
  (def-macro first [value] (quote (second (unquote value))))
  """

  test "the CLI shows one macro step with -e or the entire expansion" do
    source = @macros <> "(first 41)"

    assert capture_io(fn -> CLI.main(["--expand-1", "-e", source]) end) ==
             "(second 41)\n"

    assert capture_io(fn -> CLI.main(["--expand", "-e", source]) end) ==
             "(+ 41 1)\n"
  end

  test "one step does not run a macro nested in a declaration" do
    source = """
    (def-macro stop [] (macro-error "expansão interna"))
    (def value (stop))
    """

    assert capture_io(fn -> CLI.main(["--expand-1", "-e", source]) end) == "(def value (stop))\n"

    assert capture_io(fn -> CLI.main(["--expand", "-e", source]) end) =~
             "expansão interna"
  end

  @tag :tmp_dir
  test "file expansion loads imported macros without evaluating the source files", %{tmp_dir: dir} do
    producer = Path.join(dir, "producer.exls")
    consumer = Path.join(dir, "consumer.exls")

    File.write!(
      producer,
      @macros <>
        """
        (def prepare (fn [x] (+ x 1)))
        (def-macro build [] (prepare 9))
        (panic "o módulo não devia executar")
        """
    )

    File.write!(
      consumer,
      """
      (import "./producer.exls")
      (build)
      (first 41)
      (panic "o programa não devia executar")
      """
    )

    assert capture_io(fn -> CLI.main(["--expand-1", consumer]) end) ==
             "10\n(second 41)\n(panic \"o programa não devia executar\")\n"

    assert capture_io(fn -> CLI.main(["--expand", consumer]) end) ==
             "10\n(+ 41 1)\n(panic \"o programa não devia executar\")\n"

    assert capture_io(fn -> CLI.main(["--expand", "--typed", consumer]) end) ==
             "10\n(+ 41 1)\n(panic \"o programa não devia executar\")\n"
  end

  test "a expansão tipada mostra o teste de tipo e pode ser analisada novamente" do
    source = """
    (spec __generated_1 Unknown)
    (def __generated_1 5)
    (type-case __generated_1 (case Int n (/ n 2)) (else 0))
    (panic "mostre sem executar")
    """

    output = capture_io(fn -> CLI.main(["--expand", "--typed", "-e", source]) end)
    assert output =~ "(let [__generated_2 __generated_1]"
    assert output =~ "(if (Prelude/matches-type? __generated_2 (type-of Int))"
    assert output =~ "(panic \"mostre sem executar\")"
    assert {:ok, [_, _, _]} = Parser.parse(output)
  end

  test "prelude and user macro expansions from the demo remain parseable" do
    path = Path.expand("../samples/macro_inspection.exl", __DIR__)
    assert {:ok, expanded} = Pipeline.expand_file(path)
    output = Core.SourceFormatter.format(expanded)
    assert output =~ "(def increment (fn [value] (+ value 1)))"
    assert output =~ "(_ffi :erlang :byte_size 1)"
    assert output =~ "Prelude/matches-type?"
    assert output =~ "esperava Int"
    assert output =~ "__generated_1"
    assert {:ok, _} = Parser.parse(output)
  end

  test "quote e expansão preservam nomes qualificados ao imprimir e reanalisar" do
    source = "(def-macro qualified [] (quote [A/B/c Type/prev /])) (qualified)"
    output = capture_io(fn -> CLI.main(["--expand", "-e", source]) end)

    assert output == "[A/B/c Type/prev /]\n"

    alias Core.AST.{Identifier, Tuple}

    assert {:ok,
            [
              %Tuple{
                elements: [
                  %Identifier{module: :"A/B", name: :c},
                  %Identifier{module: :Type, name: :prev},
                  %Identifier{module: nil, name: :/}
                ]
              }
            ]} = Parser.parse(output)
  end

  test "um padrão em let sombreia a macro sem alterar a sintaxe exibida" do
    source = """
    (def-macro run [n] (quote (+ (unquote n) 100)))
    (let [[{:run run}] [{:run (fn [n] (+ n 1))}]]
      (run 41))
    """

    for mode <- [["--expand"], ["--expand", "--typed"]] do
      output = capture_io(fn -> CLI.main(mode ++ ["-e", source]) end)
      assert output =~ "{:run run}"
      assert output =~ "(run 41)"
      assert {:ok, [42], _} = Pipeline.run(output)
    end
  end

  test "the REPL expands using the current macro environment" do
    input = @macros <> ":expand-1 (first 9)\n:expand (first 9)\n:q\n"
    output = capture_io(input, fn -> REPL.start() end)
    assert output =~ "(second 9)"
    assert output =~ "(+ 9 1)"
  end
end
