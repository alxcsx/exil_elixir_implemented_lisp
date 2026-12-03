# Diagnósticos

```mermaid
flowchart TD
  A["Mensagem e metadados da AST"] --> B["Acrescenta linha e macro, quando disponíveis"]
  B --> C["Acrescenta arquivo quando o ambiente tem caminho"]
  C --> D["Mensagem de erro"]
```

| Arquivo | Função |
| --- | --- |
| [`diagnostic.ex`](diagnostic.ex) | Formata erros de checagem e atribui o erro ao arquivo. |

A checagem informa `forma especial inválida: fn na linha 1`.

```exil
(fn)
```
