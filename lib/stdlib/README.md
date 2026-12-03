# Biblioteca padrão (`lib/stdlib/`)

Fornece operadores e macros do `Prelude` (carregado por padrão) e módulos opcionais (`Extra`, `List`, `Reflection`, `Ast`, `Switch`).

## Perguntas frequentes

**Quando o `Prelude` fica disponível?**

`Pipeline.base_env/0` inicializa o `Prelude` automaticamente com operadores, tipos (`Bool`, `Num`) e macros (`is?`, `switch`, `defn`).

**Onde fica o estreitamento de tipos?**

`Prelude/matches-type?` declara `(Narrows 0 1)` via `_unsafe_ffi`; `is?` expande para ele usando `type-of`.

**Como escrever macros que manipulam AST?**

Importe `Ast` para construtores/acessores de `Core.AST` ou use `quote`/`unquote` com `(gensym)`.

**Como usar `def-overload`, `assert`, `list` ou `get-type`?**

Importe o módulo correspondente: `(import Extra)`, `(import List)` ou `(import Reflection)`.

## Arquivos

| Arquivo | Módulo | Função |
| --- | --- | --- |
| [`prelude.exl`](prelude.exl) | `Prelude` | Operadores, `Bool`, `Num`, `panic`, `absurd`, `is?`, `switch`, `defn` e `gensym`. |
| [`ast.exl`](ast.exl) | `Ast` | Construtores, acessores e predicados sobre nós `Core.AST`. |
| [`extra.exl`](extra.exl) | `Extra` | Macros `def-overload` e `assert`, além de `not` e `**`. |
| [`list.exl`](list.exl) | `List` | Funções `list`, `head`, `tail`, `length` e `append`. |
| [`reflection.exl`](reflection.exl) | `Reflection` | `get-type`, `type-info` e `instance-of?` para reflexão de tipos. |
| [`switch.exl`](switch.exl) | `Switch` | Implementa a expansão de `switch` usando `List`, `Ast` e `Reflection`. |
