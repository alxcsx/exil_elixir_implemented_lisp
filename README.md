# Exil

**Exil** (*Elixir Implemented Lisp*) é um interpretador e compilador para um dialeto Lisp estaticamente tipado, implementado em Elixir. Os programas usam expressões S, passam por expansão de macros e verificação de tipos e são executados na BEAM.

Projeto desenvolvido na disciplina de Compiladores do Centro de Informática (CIn) da Universidade Federal de Pernambuco (UFPE), com auxílio e mediação do professor Rodrigo Bonifácio.

**Integrantes:** Alexandre Candido, Giovanna Silva, João Pedro Barreto, Leonardo Moreira.

---

## Recursos

- Inferência, assinaturas explícitas, genéricos com limites, subtipagem estrutural e sobrecarga.
- Estreitamento de tipos com `is?` e seleção de ramos com `switch`.
- Macros em expressões e anotações de tipo, módulos e chamadas a Elixir e Erlang.

### Exemplo

Adaptado de [`samples/types.exl`](samples/types.exl). `ColoredPoint` exige os campos dos dois tipos da interseção:

```lisp
(def-type Locatable {:x Int :y Int})
(def-type Colorable {:color Str})
(def-type ColoredPoint (& Locatable Colorable))

(spec render-point (-> [ColoredPoint] Str))
(def render-point (fn [p] "ponto renderizado com sucesso"))

(render-point {:x 10 :y 20 :color "vermelho"})
```

## Instalação

**Pré-requisitos:** Elixir `~> 1.20` e Erlang/OTP compatível. O CI usa as versões de [`mise.toml`](mise.toml): Elixir `1.20.3-otp-29` e Erlang `29.0.4`. Se usar [mise](https://mise.jdx.dev/), rode `mise install` no repositório.

Na raiz do projeto:

```bash
mix deps.get
mix escript.build
```

O build gera `exil` na raiz. No Windows, use `escript exil` no lugar de `./exil`.

## Uso

```bash
./exil samples/basics.exl
# => {15, 12, 42, 25, 256, "igual", 50}
./exil -e '(+ 10 32)'
# => 42
./exil --repl
```

O REPL preserva definições, macros e imports entre entradas bem-sucedidas. Aceita expressões em várias linhas, `:expand <expressão>` e `:expand-1 <expressão>` para inspeção e `:q` para sair.

| Opção                     | Descrição                                                                           |
| ------------------------- | ----------------------------------------------------------------------------------- |
| `-e`, `--eval <código>`       | Lê código em vez de um arquivo.                                                     |
|                           |                                                                                     |
| `--repl`                    | Abre o modo interativo.                                                             |
|                           |                                                                                     |
| `--root <dir>`, `--std <dir>` | Define a raiz do projeto ou o diretório de busca da biblioteca padrão ( `lib/stdlib`  |
|                           | por padrão).                                                                        |
|                           |                                                                                     |
| `--expand`, `--expand-1`      | Mostra a expansão completa ou só o primeiro passo externo de cada forma.            |
|                           |                                                                                     |
| `--expand --typed`          | Mostra o resultado após normalização e verificação de tipos.                        |
|                           |                                                                                     |
| `--emit-abstract`           | Imprime as formas abstratas Erlang. Requer a geração de código Erlang.              |
|                           |                                                                                     |
| `--compile`, `--target <dir>` | Com a geração de código Erlang, grava os `.beam` da entrada e dos módulos importados  |
|                           | que o plano inclui. Sem `--target`, usa o diretório atual.                            |

Os modos de inspeção e emissão aceitam um arquivo ou `-e`. Eles podem executar código de macros, mas não executam as formas ordinárias da entrada.

## A linguagem em resumo

- **Valores:** inteiros, decimais, strings, símbolos (`:ok`), tuplas (`[1 :ok]`), mapas (`{:x 1}`) e listas criadas com `List/list`. Em `if`, apenas `:false` e `:nil` são falsos.
- **Funções:** `fn` cria funções com escopo léxico, `def` associa um nome e `defn` abrevia as duas formas. Há recursão e parâmetros variádicos (`[x | resto]`). `let` cria vínculos locais e aceita padrões de tupla e mapa.
- **Tipos:** `spec` anota uma definição; sem anotação, o verificador infere seu tipo. `def-type` declara aliases, inclusive recursivos; `U`, `&`, `->` e `forall` descrevem uniões, interseções, funções e genéricos.
- **Macros:** `def-macro` recebe argumentos como AST; `quote` e `unquote` constroem a forma que substitui a chamada.
- **FFI:** `(_ffi :erlang :byte_size 1)` cria uma função externa. Uma `spec` define o contrato estático e as verificações na fronteira; sem ela, argumentos e retorno são `Unknown`. `_unsafe_ffi` confia nos tipos declarados.

Veja o [verificador de tipos](lib/midfield/check/README.md), as [macros](lib/midfield/macros/README.md) e os [slides](slides/index.html).

## Módulos e biblioteca padrão

`def-module` agrupa definições. `(import Math)` permite usar os nomes sem prefixo; `(import Math as m)` permite chamadas como `(m/add 10 5)`.

- **`.exl`:** admite importação por nome. O nome das formas fora de `def-module` vem do caminho relativo à raiz (`std/math_utils.exl` vira `Std/MathUtils`). A raiz é dada por `--root`, pelo primeiro `.exil` encontrado nos diretórios acima do arquivo ou, na falta dele, pelo diretório do arquivo.
- **`.exls`:** script que não exige raiz e admite imports por caminho relativo, como `(import "./util.exls")`.

Imports circulares são rejeitados. O `Prelude` é carregado automaticamente e fornece `Bool`, `Num`, operadores binários (incluindo a divisão inteira `/`) e macros como `defn`, `is?` e `switch`. A [biblioteca padrão](lib/stdlib/README.md) também oferece `List`, `Extra`, `Reflection` e `Ast`.

## Arquitetura

O [`Pipeline`](lib/pipeline.ex) ordena as dependências antes de processar cada módulo:

```mermaid
flowchart LR
  Source["Código Exil"] --> Parser["Análise léxica e sintática"]
  Parser --> Plan["Planejamento de módulos"]
  Plan --> Expand["Expansão de macros"]
  Expand --> Normalize["Normalização"]
  Normalize --> Check["Verificação de tipos"]
  Check --> Engine["Motor configurado"]
  Engine --> Interpret["Interpretação"]
  Engine --> Compile["Geração de código BEAM"]
```

A [organização de `lib/`](lib/README.md) detalha as fases e os pontos de entrada.

## Exemplos

O [guia dos exemplos](samples/README.md) apresenta os programas em ordem de leitura.

Execute os programas com `./exil samples/<nome>.exl`:

| Arquivo             | Conteúdo                                       |
| ------------------- | ---------------------------------------------- |
| [`basics.exl`](samples/basics.exl)          | Literais, operadores, `if` e `let`.                |
|                     |                                                |
| [`modules.exl`](samples/modules.exl)         | Definição de módulos, imports e aliases.       |
|                     |                                                |
| [`overload.exl`](samples/overload.exl)        | `def-overload` e assinatura de interseção.       |
|                     |                                                |
| [`type_macros.exl`](samples/type_macros.exl)     | Macros dentro de `def-type` e `spec`.              |
|                     |                                                |
| [`recursive_types.exl`](samples/recursive_types.exl) | Tipos recursivos e desestruturação com `switch`. |
|                     |                                                |
| [`safe_ffi.exl`](samples/safe_ffi.exl)        | FFI com assinatura e callback.                 |

Em [`samples/errors/`](samples/errors/), [`arity_mismatch.exl`](samples/errors/arity_mismatch.exl) é rejeitado por passar três argumentos a `add`, que espera dois; [`ffi_boundary.exl`](samples/errors/ffi_boundary.exl) passa pela checagem estática e falha na execução por violar o contrato da FFI.

## Testes e CI

Rode `mix test` para executar a [suíte ExUnit](test/). O [workflow de CI](.github/workflows/elixir.yml) verifica formatação, compila sem aceitar avisos, roda os testes e gera o escript em pushes e pull requests para `main` e `master`.

## Estado do projeto

O interpretador é o motor obrigatório e executa a AST tipada sem gerar bytecode. A geração de código Erlang é opcional e é o padrão desta branch (`Backend.Compiler` em [`config/config.exs`](config/config.exs)). Para usar o interpretador no CLI, configure `Backend.Interpreter` nesse arquivo e reconstrua o escript. Os dois modos de emissão ficam indisponíveis com o interpretador.
