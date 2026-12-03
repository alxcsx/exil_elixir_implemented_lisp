# Tipagem gradual

```mermaid
flowchart TD
  A["Tipo da expressão e tipo esperado"] --> B["Resolve restrições graduais"]
  B --> C["Insere teste e adapta o valor se necessário"]
  C --> D["AST com o tipo esperado"]
```

| Arquivo | Função |
| --- | --- |
| [`gradual.ex`](gradual.ex) | Relaciona tipos graduais e decide onde inserir conversões. |
| [`runtime_cast.ex`](runtime_cast.ex) | Gera AST para testar valores e adaptar funções e dados estruturados. |

A chamada verifica `x` como `Int` durante a execução e retorna `42`.

```exil
(spec x Dynamic)
(def x 41)
(+ x 1)
```
