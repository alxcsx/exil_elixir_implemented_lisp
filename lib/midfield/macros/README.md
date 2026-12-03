# 2. Expansão de macros

```mermaid
flowchart TD
  A["AST por módulo"] --> B["Registra def-macro e processa import"]
  B --> C["Verifica e executa corpos de macro sobre argumentos AST"]
  C --> D["Expande chamadas e marca a AST gerada"]
```

| Arquivo | Função |
| --- | --- |
| [`macro_expander.ex`](macro_expander.ex) | Processa o módulo em ordem e verifica, executa e inspeciona macros. |
| [`definition.ex`](definition.ex) | Valida parâmetros fixos e rest e registra `def-macro` no ambiente. |
| [`expander.ex`](expander.ex) | Percorre a AST, resolve chamadas de macro e anota os nós gerados. |
| [`quote.ex`](quote.ex) | Compila templates `quote`, `unquote` e `unquote-splicing` em construções de AST. |
| [`type_case.ex`](type_case.ex) | Gera `let`, testes e condicionais para a macro `type-case` do Prelude. |

A chamada `(dobro 21)` expande para `(+ 21 21)`.

```exil
(def-macro dobro [x] (quote (+ (unquote x) (unquote x))))
(dobro 21)
```
