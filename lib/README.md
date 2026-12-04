# Compilador Exil (`lib/`)

## Fluxo de execução

```mermaid
graph TD
  CLI["CLI"] --> Mode{"Modo solicitado"}
  Mode -->|"REPL"| REPL["Sessão interativa"]
  Mode -->|"Arquivo ou expressão"| Input["Fonte e ambiente"]
  REPL --> Input
  Input --> Pipeline["Pipeline"]
  Pipeline -->|"Execução"| Run["Resultado e ambiente"]
  Run -->|"Próxima entrada do REPL"| REPL
  Pipeline -->|"Inspeção"| Expanded["Formas expandidas ou tipadas"]
  Expanded -->|"Emissão, se solicitada"| Artifact["Abstract Format ou arquivos BEAM"]
```

## Pontos de entrada (CLI e REPL)

[`CLI.main/1`](cli.ex) interpreta os argumentos do escript. Usa `Pipeline.run_file/2` para arquivos, `Pipeline.run/2` para `-e` e [`REPL.start/1`](repl.ex) para o modo interativo. O REPL só substitui o ambiente da sessão após uma avaliação bem-sucedida.

## Pipeline e ordem das fases

[`Pipeline`](pipeline.ex) inicializa o ambiente com o `Prelude`. Para a entrada, chama [`Parser`](parser.ex), que produz a AST; [`Modules.Plan`](midfield/modules/plan.ex) resolve imports e põe as dependências antes dos módulos que as importam. Para cada módulo, a ordem é expansão de macros, normalização (`Desugar`), verificação estática e execução da AST tipada.

`Pipeline.expand/2` e `expand_file/2` permitem inspecionar sem executar as formas ordinárias da entrada. A inspeção tipada passa também pela normalização e pelo verificador. A expansão ainda pode executar corpos de macro.

## Motor de execução configurável (`Core.Engine`)

O [contrato](core/engine.ex) é usado tanto para execução quanto para expansão de macros. `Backend.Interpreter` é o motor obrigatório. O gerador Erlang `Backend.Compiler` é opcional e vem selecionado em [`config/config.exs`](../config/config.exs); só ele fornece os modos de emissão.

## Organização das pastas

| Pasta | Responsabilidade |
| --- | --- |
| [`parser/`](parser/README.md) | Análise léxica e sintática. |
| [`core/`](core/README.md) | AST, ambientes, tipos, inferência e contrato do motor. |
| [`midfield/`](midfield/) | Planejamento de módulos, [expansão e normalização](midfield/macros/README.md), [verificação de tipos](midfield/check/README.md) e diagnósticos. |
| [`backend/`](backend/README.md) | Motores de execução e suporte compartilhado. |
| [`stdlib/`](stdlib/README.md) | Biblioteca padrão escrita em Exil. |
