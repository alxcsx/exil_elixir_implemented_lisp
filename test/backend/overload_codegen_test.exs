defmodule Backend.OverloadCodegenTest do
  use ExUnit.Case, async: true

  @moduletag :codegen

  alias Backend.Compiler

  test "assinaturas diferentes podem compartilhar um corpo BEAM" do
    source = """
    (spec id (& (-> [Int] Int) (-> [Str] Str)))
    (def id (fn [x] x))
    [(id 42) (id "texto")]
    """

    assert {:ok, [module]} = Pipeline.expand(source, expansion: :typed)
    refute inspect(Compiler.abstract(module), limit: :infinity) =~ ":dispatch_overload"
  end

  test "fechamentos com tipos refletidos diferentes exigem despacho" do
    source = """
    (spec build (& (-> [Int] (-> [] Int)) (-> [Str] (-> [] Str))))
    (def build (fn [x] (fn [] x)))
    [(build 42) (build "texto")]
    """

    assert {:ok, [module]} = Pipeline.expand(source, expansion: :typed)
    assert inspect(Compiler.abstract(module), limit: :infinity) =~ ":dispatch_overload"
  end
end
