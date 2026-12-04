defmodule CLI do
  @moduledoc """
  Interpreta argumentos de linha de comando e aciona o `Pipeline` ou o `REPL`.
  Recebe `argv`; imprime resultados, expansões, Abstract Format ou grava `.beam`.
  """

  def main(args) do
    {opts, files, _} =
      OptionParser.parse(
        args,
        switches: [
          repl: :boolean,
          compile: :boolean,
          emit_abstract: :boolean,
          target: :string,
          root: :string,
          std: :string,
          eval: :string,
          expand: :boolean,
          expand_1: :boolean,
          typed: :boolean
        ],
        aliases: [e: :eval]
      )

    pipeline_opts = root_opts(opts)
    expansion = expansion_mode(opts)
    emission? = opts[:compile] || opts[:emit_abstract]

    cond do
      emission? && (expansion || opts[:repl] || (opts[:compile] && opts[:emit_abstract])) ->
        IO.puts("escolha apenas um modo de compilação ou inspeção")

      emission? ->
        emit(opts, files, pipeline_opts)

      expansion == :invalid ->
        IO.puts("use --typed com --expand; escolha apenas uma forma de expansão")

      expansion && opts[:eval] ->
        opts[:eval]
        |> Pipeline.expand(Keyword.put(pipeline_opts, :expansion, expansion))
        |> print_expansion()

      expansion && files != [] ->
        files
        |> hd()
        |> Pipeline.expand_file(Keyword.put(pipeline_opts, :expansion, expansion))
        |> print_expansion()

      expansion ->
        IO.puts("informe um arquivo ou uma expressão com -e para expandir")

      opts[:repl] ->
        REPL.start(pipeline_opts)

      opts[:eval] ->
        run_eval(opts[:eval], pipeline_opts)

      length(files) > 0 ->
        run_file(hd(files), pipeline_opts)

      true ->
        IO.puts("Invalid Operation")
    end
  end

  defp emit(opts, files, pipeline_opts) do
    engine = Core.Engine.impl!()

    {option, callback} =
      if opts[:emit_abstract], do: {"--emit-abstract", :abstract}, else: {"--compile", :artifact}

    if Code.ensure_loaded?(engine) and function_exported?(engine, callback, 1) do
      emit(engine, callback, opts, files, pipeline_opts)
    else
      IO.puts("#{option} exige o codegen")
    end
  end

  defp emit(engine, callback, opts, files, pipeline_opts) do
    inspection =
      Keyword.merge(pipeline_opts,
        expansion: :typed,
        include_dependencies: callback == :artifact
      )

    result =
      case {opts[:eval], files} do
        {source, _} when is_binary(source) -> Pipeline.expand(source, inspection)
        {_, [file | _]} -> Pipeline.expand_file(file, inspection)
        _ -> {:error, "informe um arquivo ou uma expressão com -e para compilar"}
      end

    case result do
      {:ok, modules} ->
        if callback == :abstract do
          Enum.each(modules, fn module ->
            IO.write(:io_lib.format(~c"~tp.~n", [engine.abstract(module)]))
          end)
        else
          case write_artifacts(engine, modules, opts[:target] || File.cwd!()) do
            :ok -> :ok
            {:error, message} -> IO.puts("Erro de compilação: #{message}")
          end
        end

      {:error, message} ->
        IO.puts("Erro de compilação: #{message}")
    end
  end

  defp write_artifacts(engine, modules, target) do
    with {:ok, artifacts} <- collect_artifacts(engine, modules),
         :ok <- File.mkdir_p(target) do
      Enum.reduce_while(artifacts, :ok, fn artifact, :ok ->
        path = Path.join(target, beam_filename(artifact.name))

        with :ok <- File.mkdir_p(Path.dirname(path)),
             :ok <- File.write(path, artifact.binary) do
          IO.puts(path)
          {:cont, :ok}
        else
          {:error, reason} ->
            {:halt, {:error, "não foi possível gravar #{path}: #{:file.format_error(reason)}"}}
        end
      end)
    else
      {:error, reason} when is_atom(reason) ->
        {:error, "não foi possível criar #{target}: #{:file.format_error(reason)}"}

      {:error, _} = error ->
        error
    end
  end

  # O caminho espelha o nome BEAM, incluindo a hierarquia de módulos aninhados.
  defp beam_filename(name),
    do: Atom.to_string(name) <> ".beam"

  defp collect_artifacts(engine, modules) do
    Enum.reduce_while(modules, {:ok, []}, fn module, {:ok, acc} ->
      case engine.artifact(module) do
        {:ok, artifact} -> {:cont, {:ok, [artifact | acc]}}
        {:error, _} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, reversed} -> {:ok, Enum.reverse(reversed)}
      error -> error
    end
  end

  defp expansion_mode(opts) do
    case {opts[:expand] == true, opts[:expand_1] == true, opts[:typed] == true} do
      {true, false, false} -> :full
      {true, false, true} -> :typed
      {false, true, false} -> :once
      {false, false, false} -> nil
      _ -> :invalid
    end
  end

  def print_expansion({:ok, modules}), do: IO.puts(Core.SourceFormatter.format(modules))
  def print_expansion({:error, message}), do: IO.puts("Erro de compilação: #{message}")

  defp root_opts(opts) do
    [root: opts[:root], std: opts[:std]] |> Enum.reject(fn {_k, v} -> is_nil(v) end)
  end

  defp run_eval(code, opts) do
    case Pipeline.run(code, opts) do
      {:ok, results, _env} ->
        output =
          case results do
            [single] -> single
            multiple -> multiple
          end

        IO.puts("=> #{REPL.format_output(output)}")

      {:error, err} ->
        IO.puts("Compiler Error: #{inspect(err)}")
    end
  end

  defp run_file(file, opts) do
    case Pipeline.run_file(file, opts) do
      {:ok, results, _env} ->
        output =
          case results do
            [single] -> single
            multiple -> multiple
          end

        IO.puts("=> #{REPL.format_output(output)}")

      {:error, err} ->
        IO.puts("Compiler Error: #{inspect(err)}")
    end
  end
end
