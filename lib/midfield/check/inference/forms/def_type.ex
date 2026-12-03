defmodule Midfield.Check.Inference.Forms.DefType do
  @moduledoc """
  **Como introduz o tipo?** Cria a referência ao próprio alias, analisa o corpo e registra o tipo resultante.

  **Onde fica a definição anterior?** No ambiente usado para checar o corpo da redefinição.
  """

  alias Core.AST.{Identifier, List}
  alias Core.Env
  alias Midfield.Check.Annotations.TypeAlias

  def check_def_type(
        %List{
          elements: [
            %Identifier{module: nil, name: :"def-type"},
            %Identifier{module: nil} = name,
            type
          ]
        },
        env
      ) do
    with :ok <- TypeAlias.check_type_name(name, env) do
      prev_type = Env.get_type(env, name.name)
      key = {name.name, System.unique_integer([:positive, :monotonic])}
      type_env = Env.put_type(env, name.name, {:self_type, name.name, key, []})

      type_env =
        if prev_type,
          do: %{
            type_env
            | prev_bindings: Map.put(type_env.prev_bindings, {:type, name.name}, prev_type)
          },
          else: type_env

      with {:ok, parsed_type} <- TypeAlias.parse_type_definition(type, type_env) do
        {:ok, nil, Env.put_type(env, name.name, parsed_type)}
      end
    end
  end
end
