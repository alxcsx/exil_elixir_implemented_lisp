defmodule Midfield.Check.Inference.Forms.DefType do
  @moduledoc false

  alias Core.AST.{Identifier, List}
  alias Core.Env
  alias Midfield.Check.Annotations.TypeParser

  def check_def_type(
        %List{elements: [%Identifier{name: :"def-type"}, %Identifier{} = name, type]},
        env
      ) do
    with :ok <- TypeParser.check_type_name(name, env) do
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

      with {:ok, parsed_type} <- TypeParser.parse_type_definition(type, type_env) do
        {:ok, nil, Env.put_type(env, name.name, parsed_type)}
      end
    end
  end
end
