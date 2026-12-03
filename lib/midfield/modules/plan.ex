defmodule Midfield.Modules.Plan do
  @moduledoc """
  Resolve as formas do parser em módulos, descobre arquivos e monta o
  plano de compilação.

  `.exl` é módulo: raiz em `.exil`/`--root`/dir do arquivo, importa por nome
  de registry. `.exls` é script: sem raiz, importa por caminho relativo e só
  usa o registry para std; o nome vem do basename (`util.exls` -> `:Util`).

  Formas soltas pertencem ao módulo do arquivo (caminho relativo à raiz);
  `(def-module Nome ...)` usa o nome declarado e aninhamento compõe (`A/B`).
  Imports são resolvidos no topo do módulo. Sem caminho, vale `:__main__`.
  """

  alias Core.{AST, Env}
  alias Core.AST.{Identifier, List, Literal, Module}
  alias Midfield.Constants.SourceFiles
  alias Midfield.Modules.{Discover, Identify, Order}

  @doc "Monta o plano de compilação `[{módulo, arquivo}]` a partir das formas já parseadas da fonte."
  def build_plan(forms, env, opts \\ []) do
    with {:ok, env} <- Discover.ensure_discovered(opts[:std], env),
         {:ok, env} <- Discover.ensure_discovered(opts[:root], env),
         {:ok, ctx} <- Discover.source_ctx(env, opts),
         {:ok, name} <- Discover.entry_name(ctx),
         {:ok, plan, env} <- plan_from_forms(name, forms, ctx, env, [], false) do
      plan = Enum.uniq_by(plan, fn {module, path} -> {module.name, path} end)

      case duplicate_plan(plan) do
        nil -> {:ok, plan, env}
        {name, paths} -> {:error, "módulo duplicado: #{name} (#{Enum.join(paths, ", ")})"}
      end
    end
  end

  @doc "Lê a fonte, faz o parse e monta o plano de compilação."
  def load_plan(source, env, opts \\ []) do
    with {:ok, forms} <- Parser.parse(source) do
      build_plan(forms, env, opts)
    end
  end

  defp load_file(name, path, ctx, env, stack, skip_loaded?) do
    with {:ok, source} <- File.read(path),
         {:ok, forms} <- Parser.parse(source) do
      plan_from_forms(name, forms, %{ctx | file: path}, env, stack, skip_loaded?)
    end
  end

  defp plan_from_forms(name, forms, ctx, env, stack, skip_loaded?) do
    path = ctx.file

    cond do
      path != nil and path in stack ->
        {:error, "dependência circular: #{cycle_path(stack, path, ctx)}"}

      skip_loaded? and path != nil and Env.loaded?(env, path) ->
        {:ok, [], env}

      true ->
        with {:ok, env} <- Discover.ensure_discovered(ctx.root, env),
             {:ok, modules} <- Identify.identify_modules(forms, name),
             modules = stamp_file(modules, path),
             {:ok, modules} <- Order.order(modules),
             {:ok, modules, deps} <- resolve_imports(modules, ctx, env),
             {:ok, plan, env} <- load_deps(deps, env, [path | stack]) do
          {:ok, plan ++ Enum.map(modules, &{&1, path}), env}
        end
    end
  end

  defp load_deps(deps, env, stack) do
    Enum.reduce_while(deps, {:ok, [], env}, fn {name, path, ctx}, {:ok, plan, env} ->
      case load_file(name, path, ctx, env, stack, true) do
        {:ok, more, env} -> {:cont, {:ok, plan ++ more, env}}
        {:error, _} = error -> {:halt, error}
      end
    end)
  end

  defp resolve_imports(modules, ctx, env) do
    ctx = Map.merge(ctx, %{env: env, unit: MapSet.new(Enum.map(modules, & &1.name))})

    Enum.reduce_while(modules, {:ok, [], []}, fn %Module{} = module, {:ok, acc, deps} ->
      case resolve_body(module.body, ctx) do
        {:ok, body, new_deps} ->
          {:cont, {:ok, acc ++ [%Module{module | body: body}], deps ++ new_deps}}

        {:error, _} = error ->
          {:halt, error}
      end
    end)
    |> case do
      {:ok, modules, deps} ->
        {:ok, modules, Enum.uniq_by(deps, fn {_name, path, _ctx} -> path end)}

      {:error, _} = error ->
        error
    end
  end

  # Import com string vira nome de módulo antes de chegar no expander.

  defp resolve_body(forms, ctx) do
    Enum.reduce_while(forms, {:ok, [], []}, fn form, {:ok, acc, deps} ->
      case resolve_form(form, ctx) do
        {:ok, form, new_deps} -> {:cont, {:ok, acc ++ [form], deps ++ new_deps}}
        {:error, _} = error -> {:halt, error}
      end
    end)
  end

  defp resolve_form(
         %List{
           elements: [
             %Identifier{module: nil, name: :import} = head,
             %Literal{type: :Str, value: rel} | rest
           ]
         } = form,
         ctx
       ) do
    with {:ok, name, path, dep_ctx} <- resolve_path(rel, ctx) do
      {:ok, %List{form | elements: [head, AST.identifier(name) | rest]}, [{name, path, dep_ctx}]}
    end
  end

  defp resolve_form(
         %List{elements: [%Identifier{module: nil, name: :import}, %Identifier{} = target | _]} =
           form,
         ctx
       ) do
    mod = Identifier.module_name(target)

    cond do
      MapSet.member?(ctx.unit, mod) ->
        {:ok, form, []}

      entry = Env.get_module(ctx.env, mod) ->
        dep_ctx = %{
          file: entry.path,
          root: entry.root,
          base: ctx.base,
          kind: :module,
          opts: ctx.opts
        }

        {:ok, form, [{mod, entry.path, dep_ctx}]}

      Env.defined?(ctx.env, mod) ->
        {:ok, form, []}

      true ->
        {:error, "módulo desconhecido: #{mod}"}
    end
  end

  defp resolve_form(form, _ctx), do: {:ok, form, []}

  defp resolve_path(rel, %{kind: :module}) do
    {:error, "import por caminho só em arquivo .exls: #{rel}"}
  end

  defp resolve_path(rel, %{kind: :script} = ctx) do
    dir = if ctx.file, do: Path.dirname(ctx.file), else: ctx.base

    path =
      dir
      |> Path.join(rel)
      |> Path.expand()
      |> ensure_extension()

    with {:ok, dep_ctx} <- Discover.file_ctx(path, ctx.opts, ctx.base),
         {:ok, name} <- Discover.entry_name(dep_ctx) do
      {:ok, name, path, dep_ctx}
    end
  end

  defp duplicate_plan(plan) do
    plan
    |> Enum.group_by(fn {module, _path} -> module.name end, fn {_module, path} -> path end)
    |> Enum.find(fn {_name, paths} -> length(Enum.uniq(paths)) > 1 end)
    |> case do
      nil -> nil
      {name, paths} -> {name, Enum.uniq(paths)}
    end
  end

  defp ensure_extension(path) do
    if Path.extname(path) == "", do: path <> SourceFiles.extension(), else: path
  end

  defp cycle_path(stack, path, ctx) do
    from =
      stack
      |> Enum.reverse()
      |> Enum.drop_while(&(&1 != path))

    (from ++ [path])
    |> Enum.map_join(" -> ", &Path.relative_to(&1, ctx.root || ctx.base))
  end

  defp stamp_file(modules, nil), do: modules

  defp stamp_file(modules, path) do
    Enum.map(modules, fn %Module{} = module ->
      %Module{module | meta: Map.put(module.meta, :file, path)}
    end)
  end
end
