Code.require_file("reference_helper.exs", __DIR__)

defmodule Backend.InterpreterTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO
  alias Backend.{Interpreter, ReferenceCases}

  setup_all do
    previous = Application.fetch_env!(:exil, :engine)
    Application.put_env(:exil, :engine, Interpreter)
    on_exit(fn -> Application.put_env(:exil, :engine, previous) end)
  end

  test "the reference includes every sample and backend fixture" do
    assert ReferenceCases.expected_paths() == ReferenceCases.paths()
  end

  for path <- ReferenceCases.paths() do
    test "interpreter matches the reference observation for #{path}" do
      path = unquote(path)
      assert ReferenceCases.observe(path) == ReferenceCases.expected(path)
    end
  end

  for option <- ["--compile", "--emit-abstract"] do
    test "#{option} reports that it needs codegen" do
      option = unquote(option)
      assert capture_io(fn -> CLI.main([option, "-e", "42"]) end) == "#{option} exige o codegen\n"
    end
  end
end
