# Corrigir os 4 bloqueadores (você implementa e commita; sem push/PR/agentes)
Fonte: .agents/handoff/review-final2.md (com reproduções). Outro agente edita .md e @moduledoc agora: não
edite documentação; `git add` com caminhos explícitos; não toque em docs/slides/.
Corrija pela regra geral (sem caso especial para switch no compilador; sem formas especiais novas). Se a
causa for o desenho de type-info/switch em Exil e houver solução mais simples (ex. um primitivo geral que
calcule a forma testável de um tipo), explique antes de adotar. Um teste por bloqueador. Cada commit:
compile --warnings-as-errors, format, mix test. Linha Co-Authored-By. Resposta em até 6 linhas.
