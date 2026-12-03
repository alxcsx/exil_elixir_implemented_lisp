# Parser

O parser converte texto Exil em formas de AST com informações de linha.

```mermaid
flowchart LR
  Source["Texto"] --> Lexer["Lexer"]
  Lexer --> Tokens["Tokens e linhas"]
  Tokens --> Syntax["SyntaxAnalyzer"]
  Syntax --> Forms["Formas de AST"]
```

## Perguntas frequentes

**Como a barra é interpretada?**

`A/B/c` vira um identificador com módulo `A/B` e nome `c`. O operador `/` é um nome local.

**Onde um delimitador errado é detectado?**

`SyntaxAnalyzer` lê até o delimitador esperado e acusa fechamentos inesperados ou ausentes.

**Quem reconhece uma forma especial?**

Uma lista com `if` ou `def` chega como dado à fase seguinte, que interpreta a cabeça da forma.

## Arquivos

| Arquivo | Módulo | Função |
| --- | --- | --- |
| [`lexer.ex`](lexer.ex) | `Parser.Lexer` | Converte caracteres em tokens anotados com a linha. |
| [`syntax_analyzer.ex`](syntax_analyzer.ex) | `Parser.SyntaxAnalyzer` | Encaixa tokens em listas, tuplas, mapas e folhas de AST. |
| [`parser.ex`](../parser.ex) | `Parser` | Arquivo pai que encadeia lexer e análise sintática. |

## Exemplo

```exil
(/ 84 2)
```
