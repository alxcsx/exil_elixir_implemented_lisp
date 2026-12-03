# MIDFIELD

Responsável por processar, expandir, normalizar e validar AST antes de ser executada ou compilada.

Composto por:
- Module Manager
- Macro Expander
- Desugar
- Type Checker (`TypeChecker`, `TypeParser`, `CallChecker`, `Binding`, `DeclarationChecker`)

- Entrada: AST Bruta
- Saida: AST Validada/Anotada
