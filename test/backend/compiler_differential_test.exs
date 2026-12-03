defmodule Backend.CompilerDifferentialTest do
  use ExUnit.Case, async: true

  alias Core.Type

  @paths (Path.wildcard("samples/**/*.exl") ++ Path.wildcard("test/fixtures/codegen/*.exls"))
         |> Enum.sort()

  @reference_path Path.expand("../fixtures/codegen/reference.terms", __DIR__)
  @external_resource @reference_path
  {:ok, reference} = :file.consult(String.to_charlist(@reference_path))
  @expected Map.new(reference)

  test "the reference includes every sample and backend fixture" do
    assert Enum.sort(Map.keys(@expected)) == @paths
  end

  for path <- @paths do
    @tag timeout: 60_000
    test "BEAM matches the reference observation for #{path}" do
      path = unquote(path)
      assert observe(path) == Map.fetch!(@expected, path)
    end
  end

  defp observe(path) do
    case Pipeline.run_file(path) do
      {:ok, results, _} -> {:ok, normalize(results)}
      {:error, message} -> {:error, String.replace(message, File.cwd!(), "{ROOT}")}
    end
  end

  defp normalize(%Type.FunctionValue{} = value),
    do: {:function, value |> Type.of_value() |> Type.format()}

  defp normalize(value) when is_list(value), do: Enum.map(value, &normalize/1)

  defp normalize(value) when is_tuple(value),
    do: value |> Tuple.to_list() |> Enum.map(&normalize/1) |> List.to_tuple()

  defp normalize(value) when is_map(value),
    do: Map.new(value, fn {key, item} -> {normalize(key), normalize(item)} end)

  defp normalize(value), do: value
end
