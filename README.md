# Exil

**Exil** (*Elixir Implemented Lisp*) é um interpretador e compilador para um dialeto LISP estaticamente tipado, implementado em Elixir. Os programas são escritos em arquivos `.exl`, usam sintaxe de S-expressions e passam por verificação estática de tipos antes de serem executados.

Projeto desenvolvido na disciplina de Compiladores do Centro de Informática (CIn) da Universidade Federal de Pernambuco (UFPE).

**Integrantes:** Alexandre Candido, Giovanna Silva, João Pedro Barreto, Leonardo Moreira.

---

## Recursos

- **Básico:** inteiros, decimais, strings, operadores aritméticos e de comparação, `not`, `if` e `let`.
- **Tipos:** `def-type` com aliases, uniões (`U`), tipos estruturais de mapa, interseções (`&`) e tipos parametrizados.
- **Assinaturas:** `spec` com funções genéricas (`<>`), funções de ordem superior e listas tipadas.
- **Subtipagem estrutural:** operador `<:` e checagem em tempo de execução com `instance-of?`.
- **Funções** (`fn`, `defn`), **recursão**, **macros**, **módulos** (`def-module`, `import`) e **FFI** com Elixir.

### Exemplo

Trecho de [`samples/types.exl`](samples/types.exl):

```lisp
(def-type Localizavel {:x Int :y Int})
(def-type Colorivel {:cor Str})
(def-type PontoColorido (& Localizavel Colorivel))

;; Função genérica: <> declara a variável de tipo T
(spec identidade (<> [T] (-> [T] T)))
(def identidade (fn [x] x))

;; Função que exige o tipo de interseção
(spec renderizar-ponto (-> [PontoColorido] Str))
(def renderizar-ponto (fn [p] "ponto renderizado com sucesso"))

;; Subtipagem estrutural verificada com <:
(def sub-mapa? (<: {:x Int :y Int :z Int} {:x Int :y Int}))

(renderizar-ponto {:x 10 :y 20 :cor "vermelho"})
```

---

## Instalação

**Pré-requisitos:** Elixir `~> 1.20` e Erlang/OTP compatível. As versões estão em `mise.toml` e podem ser instaladas com [mise](https://mise.jdx.dev/).

```bash
git clone https://github.com/alxcsx/exil_elixir_implemented_lisp.git
cd exil_elixir_implemented_lisp

mise install        # opcional
mix deps.get
mix escript.build
```

O build gera o executável `exil` na raiz do projeto.

> **Windows:** use `escript exil <argumentos>` no lugar de `./exil <argumentos>`.

---

## Uso

```bash
./exil samples/basics.exl        # executa um arquivo
./exil -e "(+ 10 32)"            # avalia uma expressão
./exil --repl                    # modo interativo (digite :q para sair)
```

Exemplo de saída:

```text
$ ./exil samples/basics.exl
=> {15, 12, 42, 25, 256, "igual", 50}

$ ./exil samples/errors/arity_mismatch.exl
Compiler Error: "samples/errors/arity_mismatch.exl: soma espera 2 argumento(s), recebeu 3 na linha 11"
```

| Opção | Descrição |
| :--- | :--- |
| `-e`, `--eval <código>` | Avalia o código informado. |
| `--repl` | Inicia o modo interativo. |
| `--std <caminho>` | Diretório da biblioteca padrão (padrão: `lib/stdlib`). |
| `--root <caminho>` | Repassada ao gerenciador de módulos. |
| `--compile` | Seleciona o backend de compilação. **Ainda não implementado:** o `Backend.CodeGen` é um esboço e sempre retorna `:dummy_result`, sem gerar código. |
| `--target <alvo>` | Reservada para o modo de compilação. Atualmente sem efeito. |

Se mais de um modo for informado, a precedência é `--repl`, `--eval` e arquivo. O resultado é impresso como `=> <valor>` e os erros como `Compiler Error: <detalhes>`.

---

## Arquitetura

Cada módulo passa por seis fases, orquestradas por `Pipeline`:

```text
Código-fonte
   ▼  1. Parse        Parser.Lexer → Parser.SyntaxAnalyzer
   ▼  2. Módulos      Midfield.ModuleManager
   ▼  3. Macros       Midfield.MacroExpander
   ▼  4. Desugar      Midfield.Desugar
   ▼  5. Tipos        Midfield.TypeChecker
   ▼  6. Backend      Backend.Interpreter (padrão) | Backend.CodeGen (--compile)
```

Antes de qualquer programa, o pipeline carrega `lib/stdlib/prelude.exl`. Esse arquivo, escrito na própria linguagem, define os operadores (via FFI com Erlang) e macros como `defn` e `instance-of?`.

```text
.
├── lib/
│   ├── backend/       # Interpreter e CodeGen (CodeGen ainda é um esboço)
│   ├── core/          # AST e ambientes
│   ├── midfield/      # Módulos, macros, desugar e verificação de tipos
│   ├── parser/        # Lexer e analisador sintático
│   ├── stdlib/        # Biblioteca padrão (prelude.exl)
│   ├── cli.ex         # Interface de linha de comando
│   ├── parser.ex      # Ponto de entrada do parser
│   ├── pipeline.ex    # Orquestra as fases
│   └── repl.ex        # Modo interativo
├── samples/           # Programas de exemplo (.exl)
│   └── errors/        # Programas inválidos, que devem ser rejeitados
├── test/              # Testes automatizados
├── mise.toml          # Versões de Elixir/Erlang
└── mix.exs            # Projeto Mix e configuração do escript
```

---

## Exemplos

A pasta `samples/` reúne programas de exemplo, todos executáveis com `./exil samples/<nome>.exl`:

| Arquivo | Conteúdo |
| :--- | :--- |
| `basics.exl` | Literais, operadores, `if` e `let`. |
| `types.exl` | Uniões, interseções, tipos parametrizados, `spec`, `<:` e `instance-of?`. |
| `functions.exl` | Funções, closures e escopos com tipagem estática. |
| `recursion.exl` | Algoritmos recursivos com `spec`. |
| `data_structures.exl` | Listas, tuplas e mapas tipados. |
| `macros.exl` | Metaprogramação e macros. |
| `modules.exl` | Módulos, importação e funções tipadas. |
| `parity.exl` | Paridade com módulos e recursão mútua tipada. |
| `ffi.exl` | Interoperabilidade com Elixir e Erlang. |

A pasta `samples/errors/` reúne programas inválidos que devem ser rejeitados, um por tipo de erro:

| Arquivo | Erro |
| :--- | :--- |
| `arity_mismatch.exl` | Função de 2 parâmetros chamada com 3 argumentos. |
| `calling_non_function.exl` | Tentativa de chamar um `Int` como se fosse função. |
| `circular_dependency.exl` | Módulos `Even` e `Odd` que se importam mutuamente. |
| `generic_constraint_error.exl` | `(spec comparar (<> T (-> [T T] Bool)))` chamada com `Int` e `Str`, violando a variável de tipo `T`. |
| `structural_type_mismatch.exl` | Mapa sem o campo `:nome` exigido pelo tipo `Usuario`. |
| `unbound_identifier.exl` | Uso de um identificador não declarado. |
| `union_type_mismatch.exl` | `:cancelado` passado onde se espera `(U :ativo :inativo)`. |
| `wrong_argument_type.exl` | `String` passada onde se espera `Int`. |
| `wrong_return_type.exl` | Função declarada com retorno `Int` que retorna `Str`. |

Para ver a rejeição, rode por exemplo `./exil samples/errors/arity_mismatch.exl`.

---

## Testes

```bash
mix test
```

A suíte cobre parser, core, midfield, backend e pipeline. O workflow de CI (GitHub Actions) roda a cada push e pull request para `main`: verificação de formatação (`mix format --check-formatted`), compilação sem warnings, testes e build do executável.
