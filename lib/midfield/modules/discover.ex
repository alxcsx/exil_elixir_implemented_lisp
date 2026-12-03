defmodule Midfield.Modules.Discover do
  @moduledoc """
  **Como encontra a raiz?** Usa a opção explícita, o marcador ancestral ou o diretório do arquivo.

  **Como alimenta o registro?** Lê os arquivos `.exl` descobertos e registra nome, caminho e raiz no ambiente.
  """

  alias Core.Env
  alias Midfield.Constants.SourceFiles
  alias Midfield.Modules.Identify

  @extension SourceFiles.extension()
  @script_extension SourceFiles.script_extension()

  @doc "Registra no Env os módulos definidos nos `.exl` sob `dir`; duplicados e nomes inválidos são erro."
  def discover(dir, env) do
    dir
    |> Path.join("**/*#{@extension}")
    |> Path.wildcard()
    |> Enum.sort()
    |> Enum.reduce_while({:ok, env}, fn path, {:ok, env} ->
      case register_file(path, dir, env) do
        {:ok, env} -> {:cont, {:ok, env}}
        {:error, _} = error -> {:halt, error}
      end
    end)
  end

  @doc "Raiz: `:root`, senão o primeiro `.exil` acima, senão o diretório do arquivo."
  def root_for(path, opts \\ []) do
    expanded = Path.expand(path)
    dir = Path.dirname(expanded)

    case Keyword.get(opts, :root) do
      nil -> {:ok, find_root(dir) || dir}
      root -> {:ok, Path.expand(root)}
    end
  end

  def source_ctx(%{file: file}, opts) when is_binary(file) do
    file = Path.expand(file)
    file_ctx(file, opts, Path.dirname(file))
  end

  def source_ctx(_env, opts) do
    base = Path.expand(Keyword.get(opts, :root) || File.cwd!())
    {:ok, %{file: nil, root: nil, base: base, kind: :script, opts: opts}}
  end

  def entry_name(%{file: nil}), do: {:ok, :__main__}

  def entry_name(%{file: file, kind: :script}), do: Identify.script_name(file)

  def entry_name(%{file: file, root: root}), do: Identify.derive_name(file, root)

  def file_ctx(path, opts, base) do
    case Path.extname(path) do
      @extension ->
        with {:ok, root} <- root_for(path, opts) do
          {:ok, %{file: path, root: root, base: root, kind: :module, opts: opts}}
        end

      @script_extension ->
        {:ok, %{file: path, root: nil, base: base, kind: :script, opts: opts}}

      other ->
        {:error, "extensão desconhecida: #{other}"}
    end
  end

  def ensure_discovered(nil, env), do: {:ok, env}

  def ensure_discovered(dir, env) do
    dir = Path.expand(dir)

    cond do
      Env.discovered?(env, dir) ->
        {:ok, env}

      not File.dir?(dir) ->
        {:error, "diretório não encontrado: #{dir}"}

      true ->
        with {:ok, env} <- discover(dir, env) do
          {:ok, Env.mark_discovered(env, dir)}
        end
    end
  end

  defp find_root(dir) do
    cond do
      File.exists?(Path.join(dir, SourceFiles.root_marker())) -> dir
      Path.dirname(dir) == dir -> nil
      true -> find_root(Path.dirname(dir))
    end
  end

  defp register_file(path, dir, env) do
    with {:ok, file_module} <- Identify.derive_name(path, dir),
         {:ok, source} <- File.read(path),
         {:ok, forms} <- Parser.parse(source),
         {:ok, modules} <- Identify.identify_modules(forms, file_module) do
      Enum.reduce_while(modules, {:ok, env}, fn module, {:ok, env} ->
        case Env.get_module(env, module.name) do
          nil ->
            {:cont, {:ok, Env.put_module(env, module.name, %{path: path, root: dir})}}

          %{path: ^path} ->
            {:cont, {:ok, env}}

          %{path: other} ->
            {:halt, {:error, "módulo #{module.name} definido em #{other} e #{path}"}}
        end
      end)
    end
  end
end
