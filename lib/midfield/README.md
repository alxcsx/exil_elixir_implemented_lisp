# MIDFIELD

Responsável por processar, expandir, normalizar e validar AST antes de ser executada ou compilada.

Composto por:
- `ModuleManager`
- `MacroExpander` (`MacroExpander.Expander`, `MacroExpander.Quote`)
- `Desugar`
- `TypeChecker` (`Checker.{Module,Fn,Let,Conditional,TypeForms,Literal}`, `Call.{Arguments,Overload,Union}`, `Binding.{Inference,FFI}`, `TypeParser`, `SignatureParser`, `TypeAlias`, `DeclarationChecker`, `Diagnostic`, `Language`, `Gradual`, `RuntimeCast`)

- Entrada: AST Bruta
- Saída: AST Validada/Anotada

## Chaves de `meta` na AST

| Chave | Origem | Uso |
| :--- | :--- | :--- |
| `:line` | Parser / `MacroExpander` | Número da linha para diagnósticos e código gerado |
| `:macro` | `MacroExpander.Expander` | Nome da macro que gerou o nó |
| `:variadic` | `Parser` | Índice do parâmetro rest em `fn` |
| `:result_type` | `Call.*` / `Checker.Conditional` / `RuntimeCast` | Tipo de retorno inferido/estreitado da chamada ou `if` |
| `:checked_binding` | `Checker.Literal` / `Checker.TypeForms` | Binding resolvido do identificador ou `Type/prev` |
| `:forward_definition` | `Checker.Literal` | Chave `{module, name}` de referência antecipada |
| `:function_signature` | `Checker.Module` | Assinatura final da função em `def` |
| `:inferred_signature` | `Checker.Fn` / `DeclarationChecker` | Assinatura inferida ou verificada de `fn` |
| `:declared_signature` | `Checker.Module` | `spec` declarada antes do `def` (`nil` se ausente) |
| `:overload_variants` | `DeclarationChecker` | Lista de variantes `fn` tipadas para sobrecarga |
| `:narrows` | `Call.Arguments` | `{name, pattern}` emitido por predicado `(Narrows i j)` |
| `:exhaustive_patterns` | `TypeCase` | `{name, patterns}` para restringir sujeito de `type-case` |
| `:exhaustiveness_check` | `TypeCase` | Flag na chamada de `absurd` para checar exaustividade |
| `:ffi_signature`, `:ffi_name` | `DeclarationChecker` | Contrato de fronteira anexado a `_ffi`/`_unsafe_ffi` |

## Formato do mapa `binding`

Cada entrada em `Env.vars`, `Env.defs` ou `:checked_binding` tem a forma:

- `:type` (obrigatório): tipo canônico (`Core.Type`)
- `:arity` (obrigatório): `integer() | {:at_least, integer()} | :unknown`
- `:signature` (opcional): `%{args: [...], result: ..., type_vars: [...], bounds: %{...}, ...}`
- `:scheme` (opcional): esquema generalizado (`Core.Infer.generalize/1`)
- `:ffi_unwrap` (opcional): `true` para `_ffi` (desembrulha `{:AstLiteral, t}`)
- `:definition_key`, `:definition_dependencies` (opcional): `{module, name}` e dependências de módulo
