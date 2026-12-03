# Compilador Exil (`lib/`)

Os pontos de entrada compartilham o mesmo pipeline para executar arquivos, avaliar expressões, inspecionar macros e emitir BEAM.

## Perguntas frequentes

**Onde a entrada da CLI é interpretada?**

`CLI.main/1` lê opções e arquivos e delega ao `Pipeline`.

**Como o REPL mantém estado entre expressões?**

`REPL` reaproveita o ambiente de compilação e execução retornado pela última avaliação bem-sucedida.

**Como inspecionar sem executar o programa?**

`Pipeline.expand/2` devolve os módulos expandidos (e opcionalmente tipados) antes do backend.

## Arquivos

| Arquivo | Módulo | Função |
| --- | --- | --- |
| [`cli.ex`](cli.ex) | `CLI` | Traduz argumentos de linha de comando em chamadas do pipeline. |
| [`parser.ex`](parser.ex) | `Parser` | Encadeia análise léxica e sintática. |
| [`pipeline.ex`](pipeline.ex) | `Pipeline` | Orquestra módulos, expansão, normalização, checagem e compilação BEAM. |
| [`repl.ex`](repl.ex) | `REPL` | Executa sessão interativa reaproveitando o ambiente. |
| [`parser/`](parser/README.md) | — | Lexer e analisador sintático. |
| [`core/`](core/README.md) | — | AST, ambientes, solver de inferência e álgebra de tipos. |
| [`midfield/macros/`](midfield/macros/README.md) | — | Planejamento de módulos, expansão de macros, desugar e diagnósticos. |
| [`midfield/check/`](midfield/check/README.md) | — | Verificação de tipos, anotações, declarações e inferência. |
| [`backend/`](backend/README.md) | — | Emissão de Erlang Abstract Format, carga BEAM e runtime/FFI. |
| [`stdlib/`](stdlib/README.md) | — | Biblioteca padrão em Exil (`Prelude`, `Extra`, `List`, `Reflection`, `Switch`, `Ast`). |
