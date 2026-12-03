# Parser

Aqui o código-fonte é convertido na AST bruta.
Composto por:
- Analisador Léxico (Lexer)
- Analisador Sintático (SyntaxAnalyzer)

- Entrada: Código Fonte
- Saída: AST bruta para `Midfield.Modules.Plan`

Em `A/B/c`, a AST registra `module: :"A/B"` e `name: :c`. Em `/`,
registra `module: nil` e `name: :/`.
