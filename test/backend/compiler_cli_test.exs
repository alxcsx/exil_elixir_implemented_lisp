defmodule Backend.CompilerCLITest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureIO

  @tag :tmp_dir
  test "--compile writes loadable BEAM files for the entry and its imports without running them",
       %{tmp_dir: dir} do
    dependency = Path.join(dir, "artifact_dependency.exls")
    entry = Path.join(dir, "artifact_entry.exls")
    target = Path.join(dir, "beam")
    File.write!(dependency, "(def answer (fn [] 42))")
    File.write!(entry, ~S|(import "./artifact_dependency.exls") (panic "não executar")|)

    output = capture_io(fn -> CLI.main(["--compile", "--target", target, entry]) end)
    assert output =~ "exil.ArtifactDependency.beam"
    assert output =~ "exil.ArtifactEntry.beam"

    beam = Path.join(target, "exil.ArtifactEntry.beam")

    assert {:ok, {:"exil.ArtifactEntry", [exports: exports]}} =
             :beam_lib.chunks(String.to_charlist(beam), [:exports])

    assert {:init, 1} in exports
    assert :code.is_loaded(:"exil.ArtifactEntry") == false
  end

  test "--emit-abstract prints annotated Erlang forms without executing the program" do
    source = ~s'(def value 1)\n(panic "não executar")'
    output = capture_io(fn -> CLI.main(["--emit-abstract", "-e", source]) end)
    assert {:ok, tokens, _} = :erl_scan.string(String.to_charlist(output))
    assert {:ok, forms} = :erl_parse.parse_term(tokens)

    assert {:attribute, 1, :module, :"exil.__main__"} in forms
    assert {:attribute, 1, :export, [init: 1]} in forms
    assert output =~ "{call,2,"
  end

  @tag :tmp_dir
  test "--compile writes nested module paths loadable by name in a fresh VM", %{tmp_dir: dir} do
    entry = Path.join(dir, "nested.exls")
    target = Path.join(dir, "beam")

    File.write!(entry, "(def-module Outer (def-module Inner (def answer (fn [] 42))))")

    output =
      capture_io(fn -> CLI.main(["--compile", "--root", dir, "--target", target, entry]) end)

    refute output =~ "Erro de compilação"

    beam = Path.join(target, "exil.Outer%2FInner.beam")
    assert File.regular?(beam)

    elixir = System.find_executable("elixir")
    assert is_binary(elixir)

    {output, status} =
      System.cmd(elixir, [
        "-pa",
        target,
        "-e",
        ~S|IO.inspect(:code.load_file(:"exil.Outer%2FInner"))|
      ])

    assert status == 0, output
    assert output =~ ~S|{:module, :"exil.Outer%2FInner"}|
  end

  test "a closure from an earlier REPL input survives later compilations" do
    assert {:ok, [_], env} = Pipeline.run("(def make (fn [x] (fn [y] (+ x y))))")
    assert {:ok, [_], env} = Pipeline.run("(def add-ten (make 10))", env: env)
    assert {:ok, [12], env} = Pipeline.run("(+ 4 8)", env: env)
    assert {:ok, [13], _} = Pipeline.run("(add-ten 3)", env: env)
  end
end
