defmodule Backend.Messages do
  @moduledoc false

  alias Core.AST.Identifier
  alias Core.Type

  def function_arity(expected, received),
    do: "aridade incorreta: esperado #{expected}, recebido #{received}"

  def variadic_arity(expected, received),
    do: "aridade incorreta: esperado ao menos #{expected}, recebido #{received}"

  def undefined_variable(%Identifier{meta: meta} = identifier),
    do: "variável não definida: #{Identifier.text(identifier)} na linha #{line(meta)}"

  def ffi_arity(form, mod, fun, expected, received),
    do: "aridade incorreta para #{form} #{mod}:#{fun}: esperado #{expected}, recebido #{received}"

  def ffi_boundary(name, type, value),
    do: "erro de fronteira em #{name}: esperado #{Type.format(type)}, recebido #{inspect(value)}"

  def call_arity(meta, expected, received),
    do: "aridade incorreta na linha #{line(meta)}: esperado #{expected}, recebido #{received}"

  def not_callable(meta, callee),
    do: "não é uma função chamável na linha #{line(meta)}: #{inspect(callee)}"

  def malformed_def(meta), do: "def espera nome e expressão na linha #{line(meta)}"
  def malformed_fn, do: "fn espera parâmetros entre colchetes seguidos do corpo"
  def malformed_let, do: "let espera vetor de vínculos seguido do corpo"
  def malformed_let_pairs, do: "pares de let inválidos"
  def malformed_if, do: "if espera condição, expressão then e expressão else"
  def malformed_ffi(form), do: "#{form} espera módulo, função e aridade"

  def transient_depth, do: "limite de avaliações BEAM temporárias aninhadas excedido"
  def transient_in_use, do: "código BEAM temporário ainda está em uso"
  def persistent_limit, do: "limite de módulos BEAM com fechamentos excedido"
  def load_failure(name, reason), do: "não foi possível carregar #{name}: #{inspect(reason)}"
  def generation_failure(name, diagnostics), do: "falha ao gerar #{name}: #{diagnostics}"

  defp line(meta) when is_map(meta), do: Map.get(meta, :line, "?")
  defp line(_), do: "?"
end
