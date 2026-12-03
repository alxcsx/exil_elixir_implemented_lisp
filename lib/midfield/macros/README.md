# Módulos, expansão de macros e normalização

Planeja módulos e dependências, expande macros na BEAM e normaliza a AST antes da checagem de tipos.

```mermaid
sequenceDiagram
  participant Expander as Midfield.Macros.Expander
  participant Env as Core.Env
  participant Checker as TypeChecker
  participant Compiler as Backend.Compiler
  Expander->>Env: buscar macro no escopo
  Env-->>Expander: parâmetros e corpo
  Expander->>Checker: verificar corpo da macro
  Checker-->>Expander: corpo tipado
  Expander->>Compiler: executar macro com argumentos AST
  Compiler-->>Expander: nova AST
  Expander->>Expander: anotar linha e macro de origem
```

## Perguntas frequentes

**Como os módulos e arquivos são resolvidos?**

`Midfield.Modules.Plan` identifica `def-module` e formas soltas, descobre arquivos `.exl` na raiz (ou caminhos relativos em `.exls`) e ordena o grafo de imports rejeitando ciclos.

**Como `quote`, `unquote` e `unquote-splicing` funcionam?**

`Midfield.Macros.Quote` converte templates em construtores de `Core.AST`. `unquote` insere um nó avaliado e `unquote-splicing` expande listas/tuplas no local.

**Por que a expansão chama o `TypeChecker` e o `Backend.Compiler`?**

Corpos de `def-macro` são código Exil comum: são tipados no escopo da definição e compilados para a BEAM antes de transformar a AST.

**O que faz a normalização (`Desugar`)?**

Remove o separador `|` em parâmetros variádicos de `fn` e grava a quantidade de parâmetros fixos em `meta.variadic`.

## Arquivos

| Arquivo | Módulo | Função |
| --- | --- | --- |
| [`macro_expander.ex`](macro_expander.ex) | `Midfield.Macros.MacroExpander` | Coordena a expansão e executa corpos de macro na BEAM. |
| [`expander.ex`](expander.ex) | `Midfield.Macros.Expander` | Percorre a AST, expande chamadas e marca a origem nos nós. |
| [`definition.ex`](definition.ex) | `Midfield.Macros.Definition` | Valida e registra `def-macro` no ambiente. |
| [`quote.ex`](quote.ex) | `Midfield.Macros.Quote` | Traduz `quote`, `unquote` e `unquote-splicing` para construtores de AST. |
| [`../modules/plan.ex`](../modules/plan.ex) | `Midfield.Modules.Plan` | Monta o plano de compilação ordenado por módulo e arquivo. |
| [`../modules/discover.ex`](../modules/discover.ex) | `Midfield.Modules.Discover` | Localiza a raiz do projeto e registra módulos nos arquivos. |
| [`../modules/identify.ex`](../modules/identify.ex) | `Midfield.Modules.Identify` | Separa módulos declarados e formas soltas, qualificando nomes. |
| [`../modules/order.ex`](../modules/order.ex) | `Midfield.Modules.Order` | Ordena módulos segundo o grafo de imports e detecta ciclos. |
| [`../desugar/desugar.ex`](../desugar/desugar.ex) | `Midfield.Desugar.Desugar` | Normaliza parâmetros variádicos (`|`) na AST. |
| [`../constants/language.ex`](../constants/language.ex) | `Midfield.Constants.Language` | Conjuntos de formas especiais, FFI e operadores compartilhados. |
| [`../constants/bindings.ex`](../constants/bindings.ex) | `Midfield.Constants.Bindings` | Nomes reservados e chaves de vínculos internos. |
| [`../constants/limits.ex`](../constants/limits.ex) | `Midfield.Constants.Limits` | Limites do compilador e da VM (como versões BEAM e aridade). |
| [`../constants/source_files.ex`](../constants/source_files.ex) | `Midfield.Constants.SourceFiles` | Extensões e convenções de arquivos-fonte `.exl` e `.exls`. |
| [`../diagnostics/diagnostic.ex`](../diagnostics/diagnostic.ex) | `Midfield.Diagnostics.Diagnostic` | Formata mensagens de erro com arquivo, linha e contexto de macro. |
