# Exil

Exil é um dialeto Lisp estaticamente tipado, compilado para a BEAM por um compilador escrito em Elixir.

```mermaid
flowchart LR
  Source["Texto Exil"] --> Parser["Parser"]
  Parser -->|"AST"| Plan["Modules.Plan"]
  Plan -->|"Plano de módulos"| Macros["MacroExpander"]
  Macros -->|"AST expandida"| Desugar["Desugar"]
  Desugar -->|"AST normalizada"| Check["TypeChecker"]
  Check -->|"AST tipada"| Backend["Backend.Compiler"]
  Backend -->|"Erlang Abstract Format"| BEAM["Bytecode BEAM"]
```

## Perguntas frequentes

**Como preparo o executável?**

Com Elixir e Erlang/OTP nas versões de [mise.toml](mise.toml), rode `mix deps.get` e `mix escript.build`.

**Como executo ou inspeciono um programa?**

Passe um arquivo para `./exil` ou use `-e` para uma expressão. `--repl` abre o modo interativo, `--expand` mostra a expansão de macros e `--compile --target DIR` grava `.beam`.

**Onde vejo as regras e exemplos de tipos?**

A [especificação](docs/especificacao.md) define as regras e o [guia](docs/sistema-de-tipos.md) reúne exemplos com saídas reais.

**Como escrevo sobrecargas, macros de tipo ou tipos recursivos?**

Veja [sobrecarga](samples/overload.exl), [macros de tipo](samples/type_macros.exl) e [tipos recursivos](samples/recursive_types.exl).

**Como verifico mudanças?**

Rode `mix test`. A suíte cobre amostras aceitas, erros esperados em `samples/errors/` e geração BEAM.

**De onde veio o projeto?**

Desenvolvido na disciplina de Compiladores do CIn/UFPE por Alexandre Candido, Giovanna Silva, João Pedro Barreto e Leonardo Moreira.

## Arquivos

| Arquivo | Módulo | Função |
| --- | --- | --- |
| [`lib/`](lib/README.md) | — | Código do compilador, organizado por fase do pipeline. |
| [`samples/`](samples/) | — | Programas Exil executáveis e casos de erro em `samples/errors/`. |
| [`test/`](test/) | — | Suíte ExUnit para parser, verificador, macros e backend. |
| [`docs/`](docs/especificacao.md) | — | Especificação, guia do sistema de tipos e slides. |
| [`mix.exs`](mix.exs) | `Exil.MixProject` | Configura o projeto Elixir e o escript `./exil`. |

## Exemplo

```lisp
(+ 10 32)
```
