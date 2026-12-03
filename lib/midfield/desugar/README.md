# 3. Normalização

```mermaid
flowchart TD
  A["AST expandida"] --> B["Percorre funções e valores compostos"]
  B --> C["Remove o separador rest e registra sua posição"]
  C --> D["AST normalizada"]
```

| Arquivo | Função |
| --- | --- |
| [`desugar.ex`](desugar.ex) | Percorre a AST e normaliza as listas de parâmetros variádicos de `fn`. |

A tupla de parâmetros vira `[x xs]` na AST, com `variadic: 1` em `meta`.

```exil
(fn [x | xs] x)
```
