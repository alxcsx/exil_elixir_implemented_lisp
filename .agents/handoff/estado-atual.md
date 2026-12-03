# Estado atual (2026-12-03)

Branch `feat/sistema-de-tipos`. Compilação com `--warnings-as-errors`,
formatação e 396 testes passaram. Revisão final por outra família de
modelos sem bloqueadores. PR aberto para `master`.

## Concluído

- `get-type` descreve valores em execução. `type-of` elabora sintaxe de tipo.
- `as` verifica a subtipagem e usa o tipo indicado no resultado. Em execução,
  roda apenas a expressão. `gensym` cria um identificador fresco para macros.
- `samples/type_macros.exl` usa `Pair`, `Optional` e `Vec3` em anotações
  e mostra uma macro que gera uma declaração `def-type`.
- `let` aceita padrões irrefutáveis de tupla e mapa. `type-case` aplica o
  padrão do ramo depois de estreitar o sujeito, como em `samples/recursive_types.exl`.
- Rechecado `--compile --target` com módulos aninhados. Uma VM nova carregou
  `exil.Outer%2FInner` com `:code.load_file/1`
  (`test/backend/compiler_cli_test.exs:40`).

## Decisão sobre a expansão de type-case

O expansor existente mantém as duas marcações. No probe com um parâmetro
inferido e casos `Int` e `Str`, o código original aceita `(visit 42)`.
O final `(absurd (as tmp Never))` impôs `Never` ao parâmetro e rejeitou
a chamada. Ascrever o sujeito à união dos tipos originais dos casos também
muda o comportamento: com um caso `(-> [Int] Int)`, o teste por aridade aceitou
um sujeito `(-> [Unknown] Unknown)`, mas a ascrição rejeitou sua assinatura.

## Pendências

1. Limite de 4096 versões persistentes de módulos BEAM em sessões longas.
2. Avaliar `call`, aplicação de tipos na forma `(Type A)` e `type-info`.
3. Com `--target`, módulos aninhados carregam pelo nome codificado
   (`exil.Outer%2FInner`); o nome lógico `exil.Outer/Inner` não é encontrado.

## Decisões anteriores e verificação

FFI sem `spec` expõe `Unknown`. Accessores FFI tipados usam
`spec` com chave literal. Tipos recursivos são contrativos, sem recursão
mútua. Closures preservam o vínculo visível na definição.
Ao revisar movimentações de código, compare a AST das cláusulas com a
versão anterior. Os testes já deixaram passar mudanças em chamadas compostas,
macros com corpo vazio e imports ou `Type/prev` malformados.

Em outra máquina, rode `mise install`, `mix deps.get` e `mix test`
na branch `feat/sistema-de-tipos`. As notas locais de `.agents/` ficam
no checkout original.
