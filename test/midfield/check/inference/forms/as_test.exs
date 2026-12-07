defmodule Midfield.Check.Inference.Forms.AsTest do
  use ExUnit.Case, async: true

  test "as restringe a inferência e preserva o valor em execução" do
    source = "(def require-int (fn [x] (as x Int)))"
    assert {:ok, [42], _} = Pipeline.run(source <> " (require-int 42)")

    assert {:error, "argumento de require-int tem tipo Str, esperado Int" <> _} =
             Pipeline.run(source <> ~s| (require-int "texto")|)

    assert {:ok, [42], _} = Pipeline.run("(as (+ 40 2) Unknown)")

    assert {:error, "as exige Int, recebeu Unknown" <> _} =
             Pipeline.run("(as (as 42 Unknown) Int)")
  end

  test "as fornece a assinatura de uma chamada de função" do
    assert {:ok, [42], _} =
             Pipeline.run("""
             (spec id (& (-> [Int] Int) (-> [Str] Str)))
             (def id (fn [x] x))
             ((as id (& (-> [Int] Int) (-> [Str] Str))) 42)
             """)
  end

  test "gensym cria nomes distintos sem capturar nomes do chamador" do
    assert {:ok, [42], _} =
             Pipeline.run("""
             (def-macro add-fresh [value]
               (let [temp (gensym) other (gensym)]
                 (quote (let [(unquote temp) 1 (unquote other) 2]
                          (+ (unquote value) (+ (unquote temp) (unquote other)))))))
             (let [__generated_1 39] (add-fresh __generated_1))
             """)
  end
end
