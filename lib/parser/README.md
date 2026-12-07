# Parser

## Análise léxica

[`Parser.Lexer`](lexer.ex) lê o texto e produz tokens com a linha de origem. Espaços e comentários iniciados por `;` não viram tokens. Uma palavra inteira é testada como inteiro e depois como decimal; se não for um número, vira identificador. O prefixo `:` identifica um símbolo literal.

```mermaid
stateDiagram-v2
  state "Leitura de tokens" as Scan
  state "Comentário" as Comment
  state "String" as StringToken
  state "Palavra ou símbolo" as Word
  state "Erro léxico" as Error
  [*] --> Scan
  Scan --> Scan : espaço, nova linha ou delimitador
  Scan --> Comment : ponto e vírgula
  Comment --> Scan : nova linha
  Comment --> [*] : fim da entrada
  Scan --> StringToken : aspas de abertura
  StringToken --> StringToken : caractere ou escape
  StringToken --> Scan : aspas de fechamento
  StringToken --> Error : fim sem fechar
  Scan --> Word : início de palavra ou símbolo
  Word --> Scan : token reconhecido
  Word --> Error : dois-pontos sem nome
  Scan --> [*] : fim da entrada
```

## Análise sintática e AST

[`Parser.parse/1`](../parser.ex) passa os tokens a [`Parser.SyntaxAnalyzer`](syntax_analyzer.ex). O analisador produz uma lista de formas: parênteses viram `Core.AST.List`, colchetes viram `Core.AST.Tuple` e chaves viram `Core.AST.Map`, com os elementos agrupados em pares chave–valor. Literais e identificadores têm nós próprios.

## Identificadores qualificados

[`Core.AST.identifier/2`](../core/ast.ex) divide `A/B/c` no módulo `A/B` e no nome `c`. O operador `/` sozinho continua sendo um identificador local. A resolução de nomes e aliases não é feita pelo parser.

## Erros de sintaxe

O analisador retorna `{:error, mensagem}` para fechamento inesperado, fim da entrada antes do delimitador esperado ou mapa com número ímpar de elementos. O lexer levanta uma exceção para string não fechada ou `:` sem nome.

## Formas especiais

`if`, `def`, `def-module` e `quote` chegam como listas de AST, tal como chamadas de função. As fases seguintes é que interpretam esses nomes.
