# Parser

Converte código-fonte Exil em formas de `Core.AST` anotadas com o número de linha.

## Perguntas frequentes

**Como identificadores qualificados são lidos?**

`A/B/c` vira `Core.AST.Identifier` com módulo `A/B` e nome `c`. A barra isolada `/` é um identificador local.

**Onde delimitadores inválidos são detectados?**

`Parser.SyntaxAnalyzer` lê até o delimitador esperado e reporta fechamentos ausentes ou inesperados com a linha.

**O parser interpreta formas especiais como `if` ou `def`?**

Não. Todas as formas entre parênteses chegam como `Core.AST.List` para as fases seguintes.

## Arquivos

| Arquivo | Módulo | Função |
| --- | --- | --- |
| [`../parser.ex`](../parser.ex) | `Parser` | Encadeia lexer e analisador sintático. |
| [`lexer.ex`](lexer.ex) | `Parser.Lexer` | Converte caracteres em tokens anotados com linha. |
| [`syntax_analyzer.ex`](syntax_analyzer.ex) | `Parser.SyntaxAnalyzer` | Monta listas, tuplas, mapas, identificadores e literais de AST. |
