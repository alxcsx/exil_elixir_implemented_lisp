# Constantes

```mermaid
flowchart TD
  A["Vocabulário, caminhos e limites"] --> B["Constantes compartilhadas"]
  B --> C["Validação de nomes, resolução de arquivos e checagem"]
```

| Arquivo | Função |
| --- | --- |
| [`language.ex`](language.ex) | Nomes reservados, formas especiais, tipos removidos, operadores de tipo e primitivos de `Core.Type`. |
| [`source_files.ex`](source_files.ex) | Extensões, marcador de raiz, padrão de nomes e caminhos da biblioteca padrão. |
| [`limits.ex`](limits.ex) | Limite de expansão de macros e intervalo de aridades da FFI. |
| [`bindings.ex`](bindings.ex) | Vínculo padrão com tipo `Unknown` e aridade desconhecida. |

A definição abaixo é rejeitada porque `Int` é um nome reservado.

```exil
(def Int 1)
```
