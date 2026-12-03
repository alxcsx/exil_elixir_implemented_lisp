defmodule Core.RuntimeEnv do
  @moduledoc """
  **O que contém?** Valores locais e de módulo, além do contexto de imports e aliases.

  **Como é criado?** `from_compile_env/1` combina o escopo da compilação com valores já disponíveis.
  """

  alias Core.AST.Identifier
  alias Core.Env

  defmodule DeferredDefinition do
    @moduledoc """
    **O que guarda?** Uma definição adiada, seu ambiente e uma chave para o cache.

    **Quando é avaliada?** Quando um corpo de macro consulta seu valor durante a expansão.
    """

    defstruct [:id, :form, :env]
  end

  defstruct vars: %{},
            defs: %{},
            imports: [],
            aliases: %{},
            parent: nil,
            current_module: nil

  @doc "Cria um RuntimeEnv a partir do ambiente de compilação (Core.Env)."
  def from_compile_env(%Env{runtime_env: rt} = compile_env) do
    %Core.RuntimeEnv{
      current_module: compile_env.current_module || :__main__,
      imports: compile_env.imports,
      aliases: compile_env.aliases,
      vars: (rt && rt.vars) || %{},
      defs: (rt && rt.defs) || %{}
    }
  end

  # -- Variáveis locais

  def fetch_var(env, %Identifier{module: nil, name: key}) do
    case Env.fetch_lookup(env, :vars, key) do
      {:ok, _} = found -> found
      :error -> Env.fetch_resolve(env, :defs, key)
    end
  end

  def fetch_var(env, %Identifier{} = identifier), do: Env.fetch_resolve(env, :defs, identifier)

  def put_vars(%Core.RuntimeEnv{} = env, new_vars),
    do: %{env | vars: Map.merge(env.vars, new_vars)}

  # -- Definições de módulo

  def put_def(%Core.RuntimeEnv{} = env, name, val) do
    mod = env.current_module || :__main__
    Map.update!(env, :defs, &Map.put(&1, {mod, name}, val))
  end
end
