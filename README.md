# Exil

Exil é um dialeto Lisp estaticamente tipado, compilado para BEAM por um compilador escrito em Elixir.

```mermaid
flowchart LR
  Source["Fonte Exil"] --> Parser["Parser"]
  Parser --> Midfield["Módulos, macros e tipos"]
  Midfield --> EAF["Formato abstrato Erlang"]
  EAF --> BEAM["BEAM"]
```

## Perguntas frequentes

**Como preparo o executável?**

Com Elixir e Erlang/OTP nas versões de [mise.toml](mise.toml), instale as dependências com `mix deps.get` e gere o escript com `mix escript.build`.

**Como executo ou inspeciono um programa?**

Passe um arquivo para `./exil` ou use `-e` para uma expressão. `--repl` abre a sessão interativa e `--expand` mostra a expansão de macros.

**Onde vejo as regras de tipos?**

O [guia](docs/sistema-de-tipos.md) traz exemplos e a [especificação](docs/especificacao.md) descreve as regras.

**Onde vejo macros em tipos e padrões?**

[Macros de tipo](samples/type_macros.exl) monta anotações em `def-type` e `spec`.
[Tipos recursivos](samples/recursive_types.exl) usa testes de tipo e padrões para extrair campos.

**Como escrevo uma função sobrecarregada?**

Importe `Extra` e use `def-overload` para declarar uma assinatura e um corpo por cláusula. Use uma `spec` com `&` quando quiser escrever a função diretamente. [Exemplo de sobrecarga](samples/overload.exl)

**Como verifico as mudanças?**

Rode `mix test`. A suíte inclui programas aceitos e rejeitados e compara o resultado do backend com as referências de teste.

**De onde veio o projeto?**

Foi desenvolvido na disciplina de Compiladores do CIn/UFPE por Alexandre Candido, Giovanna Silva, João Pedro Barreto e Leonardo Moreira.

## Arquivos

| Arquivo | Módulo | Função |
| --- | --- | --- |
| [`lib/`](lib/README.md) | — | Código do compilador, organizado pelas etapas do pipeline. |
| [`samples/`](samples/) | — | Programas Exil de exemplo, com rejeições em `samples/errors/`. |
| [`test/`](test/) | — | Suíte ExUnit e casos de referência para o backend. |
| [`docs/`](docs/) | — | Guia, especificação e material da apresentação. |
| [`mix.exs`](mix.exs) | `Exil.MixProject` | Configura o projeto e a entrada do escript. |

## Exemplo

```exil
(+ 10 32)
```
