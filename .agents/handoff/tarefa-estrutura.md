# Fases 2 e 3: estrutura e simplificação (você implementa e commita; sem push/PR/agentes)
Rodar depois da revisão (corrigir antes os bloqueadores de .agents/handoff/review-final2.md) e da fase 1.
Não toque em docs/slides/. Sem mudar comportamento. Mover cláusulas literalmente e comparar AST com HEAD.
Estrutura (commits só de movimentação):
1. Achatar pastas mínimas: constants/ num arquivo, diagnostics/ e desugar/ um nível acima,
   backend/beam/loader.ex para backend.
2. Constantes: referência direta onde há um só uso; sem plumbing `@x Constants...` desnecessário.
3. Renomear Macros.MacroExpander (coordenador) para nome claro distinto de Macros.Expander;
   Midfield.Desugar.Desugar -> Midfield.Desugar.
4. core/type*, core/infer.ex: mover para uma pasta/namespace de tipos junto do verificador.
Simplificações (um commit cada):
5. Dividir backend/runtime.ex em chamadas e fronteira FFI.
6. Unificar travessias de tipo (Format, to_ast, type-info) se simplificar de fato.
7. Simplificar lib/stdlib/switch.exl usando type-info.
Se um item não simplificar, não faça e explique. Cada commit: compile --warnings-as-errors, format, mix test.
Atualizar READMEs. Resposta em até 7 linhas.
