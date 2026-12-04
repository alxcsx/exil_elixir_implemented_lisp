defmodule ExtraTest do
  use ExUnit.Case, async: true

  test "def-overload usa os nomes locais de cada cláusula e testa todos os argumentos" do
    source = """
    (import Extra)
    (Extra/def-overload combine
      ((-> [Int Int] Int) [x y] (+ x y))
      ((-> [Int Str] Str) [n text] text)
      ((-> [Str Int] Str) [word count] word))
    [(combine 40 2) (combine 1 "texto") (combine "outro" 1)]
    """

    assert {:ok, results, _} = Pipeline.run(source)
    assert List.last(results) == {42, "texto", "outro"}

    assert {:ok, [%Core.AST.Module{body: [spec, definition, _]}]} = Pipeline.expand(source)
    assert %Core.AST.List{elements: [%Core.AST.Identifier{name: :spec} | _]} = spec
    assert %Core.AST.List{elements: [%Core.AST.Identifier{name: :def} | _]} = definition
  end

  test "def-overload rejeita parâmetros de aridade incompatível e tipos não testáveis" do
    assert {:error, arity} =
             Pipeline.run("(import Extra) (def-overload f ((-> [Int] Int) [x y] x))")

    assert arity =~ "mesma aridade"

    assert {:error, untestable} =
             Pipeline.run("(import Extra) (def-overload f ((-> [Unknown] Int) [x] 1))")

    assert untestable =~ "tipo não testável"
  end

  test "Prelude fornece ** e not sem import" do
    assert {:ok, results, _} =
             Pipeline.run(
               ~S|[(** 2 3) (** 5 0) (not :true) (not :false) (not 1) (not "hello")]|
             )

    assert List.last(results) == {8, 1, false, true, false, false}
    assert {:error, msg} = Pipeline.run("(** 2)")
    assert msg =~ "espera 2 argumento(s), recebeu 1"
  end
end
