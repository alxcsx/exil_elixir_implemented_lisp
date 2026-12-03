# 4. Verificação de tipos

```mermaid
flowchart TD
  A["AST normalizada"] --> B["Coleta assinaturas antecipadas"]
  B --> C["Despacha formas e verifica definições"]
  C --> D["Completa assinaturas para execução"]
  D --> E["AST tipada e ambiente atualizado"]
```

| Arquivo | Função |
| --- | --- |
| [`type_checker.ex`](type_checker.ex) | Coordena a checagem de módulos, formas, sequências e corpos de macro. |
| [`runtime_signature.ex`](runtime_signature.ex) | Completa assinaturas verificadas com tipos de argumentos de execução e tipo para exibição. |
| [`definition_readiness.ex`](definition_readiness.ex) | Verifica se referências exigidas na inicialização já estão disponíveis. |
| [`declarations/`](declarations/README.md) | Prepara declarações e verifica valores com assinatura declarada. |
| [`annotations/`](annotations/README.md) | Interpreta a sintaxe dos tipos. |
| [`inference/`](inference/README.md) | Checa formas e chamadas e resolve seus vínculos. |
| [`gradual/`](gradual/README.md) | Resolve restrições graduais e gera conversões em AST. |

A assinatura permite checar a chamada e indica que ela produz `Int`.

```exil
(spec inc (-> [Int] Int))
(def inc (fn [n] (+ n 1)))
(inc 41)
```

## Chaves de `meta` na AST

| Chave | Origem | Uso |
| --- | --- | --- |
| `:line` | Parser e `Macros.Expander` | Número de linha para diagnósticos e código gerado |
| `:macro` | `Macros.Expander` | Nome da macro que gerou o nó |
| `:variadic` | `Desugar.Desugar` | Índice do parâmetro rest na tupla normalizada de `fn` |
| `:result_type` | `Call`, `Arguments`, `If`, `TypeForms`, `RuntimeCast` | Tipo do resultado de uma chamada, condicional, teste de subtipo ou conversão |
| `:checked_binding` | `Literal`, `TypeForms` | Vínculo resolvido para identificador ou `Type/prev` |
| `:forward_definition` | `Literal` | Chave `{module, name}` da referência adiantada |
| `:function_signature` | `Def` | Assinatura final de função em `def` |
| `:inferred_signature` | `Fn`, `Definition`, `RuntimeCast` | Assinatura de função inferida, verificada ou gerada |
| `:declared_signature` | `Def` | `spec` declarada antes do `def` (`nil` se ausente) |
| `:overload_variants` | `Definition` | Lista de variantes `fn` tipadas para sobrecarga |
| `:narrows` | `Narrowing` | Par `{name, pattern}` de predicado com `(Narrows i j)` |
| `:exhaustive_patterns` | `Macros.TypeCase` | Par `{name, patterns}` que restringe o sujeito de `type-case` |
| `:exhaustiveness_check` | `Macros.TypeCase` | Marca a chamada de `absurd` para verificar exaustividade |
| `:ffi_signature`, `:ffi_name` | `Definition` | Contrato e nome anexados a `_ffi` e `_unsafe_ffi` |
