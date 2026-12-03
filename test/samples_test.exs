defmodule SamplesTest do
  use ExUnit.Case, async: true

  # Each entry is deliberately specific to the rule demonstrated by the file.
  @errors %{
    "arity_mismatch.exl" => "add espera 2 argumento(s), recebeu 3",
    "audit_equivalent_union.exl" => "argumento de /",
    "audit_nested_rigid_variable.exl" => "valor do tipo A não pode ser chamado",
    "ffi_nested_function.exl" => "erro de fronteira em cap: esperado Str, recebido 5",
    "audit_generic_bound.exl" => "argumento de bad tem tipo (List Str), esperado (List Int)",
    "audit_parameter.exl" => "chamadas incompatíveis do parâmetro x",
    "audit_recursion.exl" => "definição recursiva incompatível: Str não é subtipo de Int",
    "audit_function_union.exl" => "argumento de f tem tipo Str",
    "audit_non_callable_union.exl" => "valor não pode ser chamado",
    "audit_rigid_variable.exl" => "valor do tipo A não pode ser chamado",
    "calling_non_function.exl" => "valor do tipo Int não pode ser chamado",
    "calling_unknown.exl" => "valor do tipo Unknown não pode ser chamado",
    "circular_dependency.exl" => "dependência circular",
    "ffi_boundary.exl" => "erro de fronteira em size: esperado Str, recebido 3",
    "ffi_unknown_in_macro.exl" => "argumento de + tem tipo Unknown",
    "ffi_boundary_in_macro.exl" => "erro de fronteira em size: esperado Str, recebido 3",
    "unsafe_ffi_without_type.exl" => "argumento de + tem tipo Unknown",
    "ffi_unknown_without_narrowing.exl" => "argumento de + tem tipo Unknown",
    "removed_any.exl" => "Any foi removido; use Unknown",
    "removed_dynamic.exl" => "Dynamic foi removido; use Unknown",
    "unknown_without_narrowing.exl" => "argumento de / tem tipo Unknown, esperado Int",
    "forward_function_before_definition.exl" =>
      "even? depende de odd?, que ainda não foi definido, na linha 5",
    "generic_constraint_error.exl" => "argumento de compare",
    "is_untestable_type.exl" => "tipo não testável: Unknown",
    "macro_error.exl" => "problema da macro na linha 3 (na expansão de fail)",
    "never_absurd.exl" => "argumento de absurd: esperado Never; tipos restantes: Int",
    "conflicting_parameter.exl" => "chamadas incompatíveis do parâmetro g",
    "overload_arity.exl" => "specs de f exigem funções com a mesma aridade",
    "structural_type_mismatch.exl" => "esperado {:id Int :name Str}",
    "incomplete_type_case.exl" => "tipos restantes: Str",
    "unbound_identifier.exl" => "identificador não declarado: missing_variable",
    "union_type_mismatch.exl" => "argumento de change-state tem tipo :cancelled",
    "wrong_argument_type.exl" => "argumento de double tem tipo Str, esperado Int",
    "wrong_return_type.exl" => "retorno da função tem tipo Str, esperado Int"
  }

  test "all successful samples execute" do
    paths = Path.wildcard("samples/*.exl")
    assert paths != []

    for path <- paths do
      assert {:ok, _, _} = Pipeline.run_file(path), "sample failed: #{path}"
    end

    assert {:ok, [{6, 20}], _} = Pipeline.run_file("samples/recursive_types.exl")
  end

  test "FFI boundary example passes type checking before failing at runtime" do
    source = File.read!("samples/errors/ffi_boundary.exl")
    assert {:ok, forms} = Parser.parse(source)
    env = %{Pipeline.base_env() | current_module: :__main__}
    module = %Core.AST.Module{name: :__main__, body: forms}
    assert {:ok, expanded, env} = Midfield.Macros.MacroExpander.run(module, Core.Env.new(env))
    assert {:ok, desugared} = Midfield.Desugar.Desugar.run(expanded)
    assert {:ok, _, _} = Midfield.Check.TypeChecker.run(desugared, env)
    assert {:error, message} = Pipeline.run(source)
    assert message =~ "erro de fronteira em size: esperado Str, recebido 3"
  end

  test "every error sample fails for its documented reason" do
    paths = Path.wildcard("samples/errors/*.exl")
    assert Enum.sort(Enum.map(paths, &Path.basename/1)) == Enum.sort(Map.keys(@errors))

    for path <- paths do
      assert {:error, message} = Pipeline.run_file(path), "sample unexpectedly succeeded: #{path}"

      assert message =~ Map.fetch!(@errors, Path.basename(path)),
             "unexpected error for #{path}: #{inspect(message)}"
    end
  end
end
