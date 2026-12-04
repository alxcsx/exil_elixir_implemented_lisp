# Biblioteca padrão (`lib/stdlib/`)

## Prelude

[`Pipeline.base_env/0`](../pipeline.ex) carrega [`Prelude`](prelude.exl) automaticamente. O módulo define `Bool`, `Num`, operadores aritméticos e de comparação, `panic`, `absurd` e `gensym`, além das macros `defn`, `is?` e `switch`.

```mermaid
mindmap
  root((Biblioteca padrão))
    Prelude
      Tipos e operadores
      Macros de uso geral
    List
      Construção e acesso a listas
    Extra
      Utilitários e sobrecarga
    Switch
      Seleção e estreitamento
    Reflection
      Inspeção de tipos
    Ast
      Construção e acesso a nós
```

## List e Extra

Importe [`List`](list.exl) para usar `list`, `head`, `tail`, `length`, `append` e `tuple-to-list`. O Prelude já fornece `not` e potência inteira (`**`). [`Extra`](extra.exl) fornece as macros `assert` e `def-overload`. `assert` expande para um `if` que chama `panic` quando a condição falha; `def-overload` gera uma assinatura de interseção e uma função que testa os argumentos.

## Switch e estreitamento

`Prelude/is?` expande para `Prelude/matches-type?`, que declara `Narrows` e permite ao verificador refinar os ramos. [`Switch`](switch.exl) implementa a expansão da macro `switch` do Prelude. Ela avalia o valor uma vez, testa os ramos `(case [Tipo padrão] corpo...)` na ordem e desestrutura o valor no ramo escolhido. Sem `else`, o verificador exige cobertura do tipo da entrada.

## Reflection

[`Reflection`](reflection.exl) fornece `get-type` para obter o tipo observado de um valor e `type-info` para obter a AST de um tipo com o alias desdobrado um nível. `instance-of?` compara o tipo observado ao alvo por subtipagem, sem o estreitamento de `is?`.

## Macros com Ast

[`Ast`](ast.exl) expõe construtores como `id`, `int` e `call`, predicados como `id?` e acessores como `elements` e `pairs`. Use essas funções quando for preciso examinar ou montar nós diretamente; `quote` e `unquote` bastam para formas com estrutura fixa.
