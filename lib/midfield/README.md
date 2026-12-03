# Midfield

```mermaid
flowchart TD
  A["AST do parser"] --> B["1. Plano de módulos"]
  B --> C["2. Expansão de macros"]
  C --> D["3. Normalização"]
  D --> E["4. Verificação de tipos"]
  E --> F["AST tipada para o Backend"]
  C -.->|verifica corpos de macro| E
```

| Arquivo | Função |
| --- | --- |
| [`modules/`](modules/README.md) | Identifica módulos, descobre dependências e monta o plano. |
| [`macros/`](macros/README.md) | Registra e executa macros, expandindo chamadas. |
| [`desugar/`](desugar/README.md) | Normaliza a representação de parâmetros variádicos. |
| [`check/`](check/README.md) | Resolve vínculos, infere tipos e insere checagens graduais. |
| [`constants/`](constants/README.md) | Vocabulário e valores compartilhados pelas fases. |
| [`diagnostics/`](diagnostics/README.md) | Formata erros com os dados disponíveis da fonte. |

A macro do Prelude gera uma definição de função. A chamada é verificada e retorna `42`.

```exil
(defn inc [n] (+ n 1))
(inc 41)
```
