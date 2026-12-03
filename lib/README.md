# Compilador Exil

Os pontos de entrada usam o mesmo pipeline para executar arquivos, avaliar expressões e inspecionar macros.

```mermaid
sequenceDiagram
  participant Interface as CLI ou REPL
  participant Pipeline
  participant Parser
  participant Midfield
  participant Backend
  Interface->>Pipeline: fonte e opções
  Pipeline->>Parser: analisar fonte
  Parser-->>Pipeline: formas
  Pipeline->>Midfield: planejar, expandir e verificar
  Midfield-->>Pipeline: módulos tipados
  Pipeline->>Backend: compilar e inicializar
  Backend-->>Interface: resultado pelo pipeline
```

## Perguntas frequentes

**Onde configuro o arquivo de entrada?**

`CLI.main/1` interpreta os argumentos e repassa a raiz e a biblioteca padrão ao pipeline.

**Onde fica o estado do REPL?**

A sessão reaproveita o ambiente devolvido pela última avaliação bem-sucedida.

**Onde termino antes de executar?**

`Pipeline.expand/2` devolve módulos para inspeção. A CLI usa a expansão tipada para pedir o formato abstrato ou gravar artefatos BEAM.

## Arquivos

| Arquivo | Módulo | Função |
| --- | --- | --- |
| [`cli.ex`](cli.ex) | `CLI` | Traduz argumentos da linha de comando em operações do pipeline. |
| [`parser.ex`](parser.ex) | `Parser` | Encadeia a análise léxica e a sintática. |
| [`pipeline.ex`](pipeline.ex) | `Pipeline` | Organiza carregamento, expansão, normalização, checagem e backend. |
| [`repl.ex`](repl.ex) | `REPL` | Lê expressões e reaproveita o ambiente entre entradas da sessão. |
| [`parser/`](parser/README.md) | — | Analisa caracteres e constrói a AST. |
| [`core/`](core/README.md) | — | Fornece estruturas e operações compartilhadas. |
| [`midfield/`](midfield/README.md) | — | Planeja módulos e transforma a AST até a checagem. |
| [`backend/`](backend/README.md) | — | Emite, compila e executa os módulos na BEAM. |
| [`stdlib/`](stdlib/README.md) | — | Fornece o Prelude e as operações de AST para macros. |
