# Anotações de tipo

```mermaid
flowchart TD
  A["AST de um tipo ou spec"] --> B["Resolve construtores, aliases e parâmetros"]
  B --> C["Verifica limites e recursão"]
  C --> D["Tipo canônico ou assinatura"]
```

| Arquivo | Função |
| --- | --- |
| [`type_parser.ex`](type_parser.ex) | Interpreta expressões de tipo e consulta relações de subtipagem. |
| [`signature_parser.ex`](signature_parser.ex) | Lê `spec`, parâmetros `forall`, limites e assinaturas de função. |
| [`type_alias.ex`](type_alias.ex) | Valida nomes e parâmetros e constrói aliases, inclusive recursivos. |

O alias `Numero` representa a união de `Int` e `Float`. A consulta retorna `:true`.

```exil
(def-type Numero (U Int Float))
(<: Int Numero)
```
