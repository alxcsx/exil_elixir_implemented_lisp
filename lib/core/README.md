# Core (AST, ambientes, inferência e tipos)

Define a representação da AST, os ambientes de compilação/execução, o solver de restrições e a álgebra de tipos.

```mermaid
flowchart BT
  Never["Never (fundo)"] --> Int["Int"]
  Never --> Float["Float"]
  Never --> Str["Str"]
  Never --> Symbol["Symbol / literais"]
  Never --> Fn["(-> [A] B)"]
  Never --> Coll["List / Tuple / Map"]
  Int --> Num["Num = (U Int Float)"]
  Float --> Num
  Num --> Unknown["Unknown (topo)"]
  Str --> Unknown
  Symbol --> Unknown
  Fn --> Unknown
  Coll --> Unknown
```

## Perguntas frequentes

**Qual a diferença entre `Env` e `RuntimeEnv`?**

`Core.Env` guarda vínculos estáticos, macros e aliases na compilação. `Core.RuntimeEnv` guarda valores e módulos carregados em execução.

**Como tipos recursivos são comparados na subtipagem?**

`Core.Type.Subtype` desdobra aliases recursivos sob demanda e registra pares já visitados para garantir terminação coindutiva.

**O que `Core.Type.Narrow` faz para funções?**

Gera padrões testáveis apenas pela aridade; a partir de `Unknown`, produz `(-> [Never ...] Unknown)`.

**Como a inferência resolve restrições?**

`Core.Infer` mantém limites inferiores e superiores por variável de inferência e `describe/2` formata o resultado para diagnósticos.

## Arquivos

| Arquivo | Módulo | Função |
| --- | --- | --- |
| [`ast.ex`](ast.ex) | `Core.AST` | Nós da AST, metadados, construtores e `gensym`. |
| [`env.ex`](env.ex) | `Core.Env` | Escopo de compilação, imports, aliases e resolução de nomes. |
| [`infer.ex`](infer.ex) | `Core.Infer` | Solver de restrições de subtipagem e variáveis rígidas. |
| [`runtime_env.ex`](runtime_env.ex) | `Core.RuntimeEnv` | Estado de execução e vínculos de valores por módulo. |
| [`source_formatter.ex`](source_formatter.ex) | `Core.SourceFormatter` | Formata nós da AST de volta em texto Exil legível. |
| [`type.ex`](type.ex) | `Core.Type` | API canônica de tipos, `join`, `meet` e inspeção de valores. |
| [`type/subtype.ex`](type/subtype.ex) | `Core.Type.Subtype` | Subtipagem estrutural, coindutiva, uniões, interseções e funções. |
| [`type/narrow.ex`](type/narrow.ex) | `Core.Type.Narrow` | Refinamento (`refine`), subtração (`subtract`) e testes de tipo. |
| [`type/format.ex`](type/format.ex) | `Core.Type.Format` | Formata descritores de tipo na sintaxe Exil. |
