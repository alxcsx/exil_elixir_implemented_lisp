# Expansão de macros

A expansão avalia código de macro sobre argumentos em AST para produzir formas Exil expandidas.

```mermaid
sequenceDiagram
  participant Expander
  participant Env
  participant Compiler as Backend.Compiler
  Expander->>Env: buscar macro no escopo
  Env-->>Expander: parâmetros e corpo verificado
  Expander->>Compiler: avaliar corpo com argumentos AST
  Compiler-->>Expander: nó resultante
  Expander->>Expander: marcar origem e continuar a expansão
```

## Perguntas frequentes

**O que acontece com `def-macro`?**

A expansão guarda parâmetros e corpo no ambiente e retira a declaração da AST executável.

**Como um template incorpora expressões?**

`quote` monta nós. `unquote` avalia uma expressão e `unquote-splicing` insere os elementos de uma lista ou tupla.

**Uma macro pode consultar um `def` anterior?**

Sim. Durante a expansão, o valor é avaliado sob demanda e a avaliação é reutilizada na mesma passagem.

## Arquivos

| Arquivo | Módulo | Função |
| --- | --- | --- |
| [`definition.ex`](definition.ex) | `Midfield.Macros.Definition` | Valida a forma de uma macro e registra seus parâmetros e corpo. |
| [`expander.ex`](expander.ex) | `Midfield.Macros.Expander` | Percorre a AST, resolve chamadas de macro e marca a origem. |
| [`macro_expander.ex`](macro_expander.ex) | `Midfield.Macros.MacroExpander` | Coordena a expansão e executa corpos de macro na BEAM. |
| [`quote.ex`](quote.ex) | `Midfield.Macros.Quote` | Traduz templates para construções de AST avaliáveis. |
| [`type_case.ex`](type_case.ex) | `Midfield.Macros.TypeCase` | Desdobra os ramos de `type-case` em testes e padrões de `let`. |

## Exemplo

```exil
(def-macro inc [x] (quote (+ (unquote x) 1)))
(inc 41)
```
