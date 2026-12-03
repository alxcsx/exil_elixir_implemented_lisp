# Core

O Core define as estruturas de AST, os ambientes e a álgebra de tipos compartilhados pelas fases.

```mermaid
classDiagram
  class ASTModule {
    name
    body
    meta
  }
  class Identifier {
    module
    name
    meta
  }
  class Literal {
    type
    value
    meta
  }
  class List {
    elements
    meta
  }
  class Tuple {
    elements
    meta
  }
  class Map {
    pairs
    meta
  }
  ASTModule *-- Identifier : forma
  ASTModule *-- List : forma
  List o-- Tuple : elemento possível
  List o-- Identifier : elemento possível
  Tuple o-- Literal : elemento possível
  Map o-- Literal : chave possível
```

## Perguntas frequentes

**Onde consulto o tipo de um nome?**

`Env` guarda vínculos da compilação. `RuntimeEnv` guarda os valores usados ao executar o código gerado.

**Como funcionam os nomes qualificados?**

`Identifier` separa módulo e nome local. `Env` resolve o prefixo no contexto de imports e aliases.

**Onde vejo o que a inferência sabe?**

`Infer` mantém limites das variáveis de tipo. `describe/2` resolve esses limites para a apresentação.

## Arquivos

| Arquivo | Módulo | Função |
| --- | --- | --- |
| [`ast.ex`](ast.ex) | `Core.AST` | Define os nós e os construtores usados pelo parser e pelas macros. |
| [`env.ex`](env.ex) | `Core.Env` | Armazena vínculos de compilação e resolve nomes no escopo. |
| [`infer.ex`](infer.ex) | `Core.Infer` | Propaga restrições de subtipagem entre variáveis de inferência. |
| [`runtime_env.ex`](runtime_env.ex) | `Core.RuntimeEnv` | Transporta o estado de execução e os vínculos de valores. |
| [`source_formatter.ex`](source_formatter.ex) | `Core.SourceFormatter` | Reconstitui código Exil legível a partir da AST. |
| [`type.ex`](type.ex) | `Core.Type` | Expõe a representação canônica e as operações sobre tipos. |
| [`type/`](type/README.md) | — | Implementa relações, estreitamento e formatação de tipos. |
