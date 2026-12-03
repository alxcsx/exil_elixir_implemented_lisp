defmodule Midfield.Check.Annotations.TypeInfo do
  @moduledoc """
  Implementa `Reflection/type-info`, desdobrando aliases de tipo um nível.
  Recebe descritor em execução ou AST de tipo em macro; devolve AST da sintaxe do tipo.
  """

  alias Core.{AST, Env, Type}
  alias Midfield.Check.Annotations.TypeParser
  alias Midfield.Macros.MacroExpander

  def resolve(%AST.Literal{type: :Type, value: type}), do: Type.to_ast(type)

  def resolve(node)
      when is_struct(node, AST.Identifier) or is_struct(node, AST.List) or
             is_struct(node, AST.Tuple) or is_struct(node, AST.Map) or
             is_struct(node, AST.Literal) do
    env = MacroExpander.current_env() || Env.new()

    case TypeParser.parse_type(node, env) do
      {:ok, parsed} -> Type.to_ast(parsed)
      {:error, message} -> raise message
    end
  end

  def resolve(type), do: Type.to_ast(type)
end
