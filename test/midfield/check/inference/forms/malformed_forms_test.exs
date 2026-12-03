defmodule Midfield.Check.Inference.Forms.MalformedFormsTest do
  use ExUnit.Case, async: true

  # Formas malformadas devem virar erro de compilação, nunca falha interna.
  test "import e Type/prev malformados" do
    assert {:error, message} = Pipeline.run("(import)")
    assert message =~ "identificador não declarado: import"

    assert {:error, message} = Pipeline.run("(spec x ((Type/prev 1) Int)) 1")
    assert message =~ "Type/prev espera um identificador"
  end
end
