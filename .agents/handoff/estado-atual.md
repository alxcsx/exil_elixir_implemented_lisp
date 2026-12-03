# Estado atual (2026-12-03, ~16:30) - leia primeiro

Branch `feat/sistema-de-tipos`. O PR #5 (para `master`) ainda está em 6f4c4f8: o usuário quer atualizá-lo
só no final. Em 1a9e2aa, `mix compile --warnings-as-errors`, `mix format --check-formatted` e 406 testes
passaram.

## Feito desde o PR
- `def-overload` em `Extra`; ramos inalcançáveis (`Never`) não entram no tipo do `if`; `spec-overload` removido.
- Módulos `List`, `Reflection`, `Switch`; `Extra` com assert/not/**; `macro-error` e macro `prev` removidos.
- `type-case` virou `switch`, macro pura em Exil: `(case [Tipo padrão] corpo...)`.
- `Reflection/type-info` (execução e macros). Import não vaza resultados.
- Docs consolidadas: 8 READMEs, 5 gráficos Mermaid, `@moduledoc` de 1-2 linhas.
- Slides reescritos (14 slides, 36 passos); ainda sem aprovação final.

## Pendente, em ordem
1. **4 bloqueadores NÃO corrigidos**: `review-final2.md` (tarefa em `tarefa-bloqueadores.md`; as linhas
   citadas de lib/ podem ter deslocado após 1a9e2aa). Avaliar um primitivo geral que calcule a forma
   testável de um tipo, em vez de reconstruí-la em Exil (explicar antes de adotar).
2. Fases 2 e 3 de estrutura/simplificação: `tarefa-estrutura.md` (aprovadas pelo usuário).
3. Revisão por outra família de modelos: Gemini escreveu quase tudo desde a280a43 (inclusive docs e slides).
4. Atualizar o PR #5 e a descrição dele (`type-case` e `spec-overload` mudaram). Só no final.

## Limites e ideias futuras
- 4096 módulos BEAM persistentes; com `--target`, módulos aninhados carregam só pelo nome codificado.
- `call` dinâmico por símbolo, `(Type A)`, traits por macro (`def-trait`/`impl`): só discutidos.

## Preferências do usuário
Protótipo para aula; sem compatibilidade; poucas formas especiais (açúcar na stdlib, compilador com blocos
gerais); sem `Dynamic`; anotação `(as x T)`; slides sem caixas dentro de caixas, com código animado.
Código em inglês; comentários, docs e erros em português.

## Delegação
- agy já reescreveu código dito "movido" e incluiu slides num commit contra a instrução: conferir diffs e AST.
- copilot no Mac falha: o hook agent-gate sai com código 126 no sandbox.
- A maioria das notas de `.agents/` não é versionada e fica no Mac.

## Em outra máquina
Atualizar a branch com os commits novos, depois `mise install`, `mix deps.get` e `mix test`.
O remoto mudou para `github.com/alxcsx/exil_elixir_implemented_lisp`.
