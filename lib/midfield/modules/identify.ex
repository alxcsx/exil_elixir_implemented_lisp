defmodule Midfield.Modules.Identify do
  @moduledoc """
  **Como nomeia módulos aninhados?** Combina o prefixo do módulo pai com o nome declarado.

  **Como deriva nomes de arquivos?** Valida segmentos e os converte para o formato usado no registro de módulos.
  """

  alias Core.AST.{Identifier, List, Module}
  alias Midfield.Constants.SourceFiles

  def identify_modules(forms, file_module \\ nil) do
    {declared, loose} = extract_modules(forms, nil)
    modules = declared ++ main_module(loose, file_module)

    case duplicate_module(modules) do
      nil -> {:ok, modules}
      name -> {:error, "módulo duplicado: #{name}"}
    end
  end

  @doc """
  Nome do módulo pelo caminho relativo a `root`:
  `std/math_utils.exl` -> `:"Std/MathUtils"`.
  """
  def derive_name(path, root) do
    path = Path.expand(path)
    root = Path.expand(root)
    relative = Path.relative_to(path, root)

    if relative == path do
      {:error, "arquivo fora da raiz: #{path}"}
    else
      relative
      |> Path.rootname()
      |> String.split("/")
      |> segments_name()
    end
  end

  defp segments_name(segments) do
    case Enum.find(segments, &(not Regex.match?(SourceFiles.segment(), &1))) do
      nil -> {:ok, segments |> Enum.map_join("/", &pascal_case/1) |> String.to_atom()}
      segment -> {:error, "segmento de arquivo inválido: #{segment}"}
    end
  end

  def script_name(path) do
    base = path |> Path.basename() |> Path.rootname()

    if Regex.match?(SourceFiles.segment(), base) do
      {:ok, base |> pascal_case() |> String.to_atom()}
    else
      {:error, "nome de script inválido: #{base}"}
    end
  end

  defp extract_modules(forms, prefix) do
    Enum.reduce(forms, {[], []}, fn
      %List{
        elements: [%Identifier{module: nil, name: :"def-module"}, %Identifier{} = name | body],
        meta: meta
      },
      {modules, loose} ->
        full = qualify(Identifier.module_name(name), prefix)
        {nested, own_body} = extract_modules(body, full)
        {modules ++ nested ++ [%Module{name: full, body: own_body, meta: meta}], loose}

      form, {modules, loose} ->
        {modules, loose ++ [form]}
    end)
  end

  defp main_module([], _file_module), do: []

  defp main_module(forms, nil),
    do: [%Module{name: :__main__, body: forms, meta: %{line: 0}}]

  defp main_module(forms, file_module),
    do: [%Module{name: file_module, body: forms, meta: %{line: 0}}]

  defp qualify(name, nil), do: name

  defp qualify(name, prefix), do: :"#{prefix}/#{name}"

  defp duplicate_module(modules) do
    modules
    |> Enum.map(& &1.name)
    |> Enum.frequencies()
    |> Enum.find(fn {_name, count} -> count > 1 end)
    |> case do
      nil -> nil
      {name, _count} -> name
    end
  end

  defp pascal_case(segment) do
    segment
    |> String.split(["_", "-"], trim: true)
    |> Enum.map_join(&String.capitalize/1)
  end
end
