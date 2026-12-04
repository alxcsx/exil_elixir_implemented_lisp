# Exil

**Exil** (*Elixir Implemented Lisp*) é um interpretador e compilador para um dialeto LISP estaticamente tipado, implementado em Elixir. Os programas usam S-expressions, passam por macro expansão e verificação estática de tipos e são executados sobre a BEAM.

Projeto desenvolvido na disciplina de Compiladores do Centro de Informática (CIn) da Universidade Federal de Pernambuco (UFPE), com auxílio e mediação do professor Rodrigo Bonifácio.

**Integrantes:** Alexandre Candido, Giovanna Silva, João Pedro Barreto, Leonardo Moreira.

---

## Recursos

- **Básico:** inteiros, decimais, strings, keywords (`:ok`), operadores aritméticos e de comparação, `not`, `if` e `let`.
- **Estruturas:** listas (`(list 1 2)`), tuplas (`[1 :ok]`) e mapas (`{:a 1}`).
- **Funções:** `fn`, `defn`, closures, recursão e parâmetros variádicos (`[x | resto]`).
- **Tipos:** `def-type` com aliases, uniões (`U`), interseções (`&`), tipos estruturais de mapa, tipos de função (`->`) e tipos parametrizados (`forall`).
- **Assinaturas:** `spec` com funções genéricas, limites de tipo, funções de ordem superior e listas tipadas. Funções sem `spec` têm os tipos inferidos.
- **Subtipagem estrutural:** operador `<:`, `type-of`, `instance-of?` e `typecase`.
- **Macros** (`def-macro`, `quote`, `unquote`), **módulos** (`def-module`, `import`) e **FFI** com Elixir e Erlang.

### Exemplo

Trecho de [`samples/types.exl`](samples/types.exl):

```lisp
(def-type Localizavel {:x Int :y Int})
(def-type Colorivel {:cor Str})
(def-type PontoColorido (& Localizavel Colorivel))

;; Função genérica: forall declara a variável de tipo T
(spec identidade (forall [T] (-> [T] T)))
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

Exemplo de saída (os erros trazem o caminho absoluto do arquivo):

```text
$ ./exil samples/basics.exl
=> {15, 12, 42, 25, 256, "igual", 50}

$ ./exil samples/errors/arity_mismatch.exl
Compiler Error: "/caminho/para/samples/errors/arity_mismatch.exl: soma espera 2 argumento(s), recebeu 3 na linha 11"
```

| Opção | Descrição |
| :--- | :--- |
| `-e`, `--eval <código>` | Avalia o código informado. |
| `--repl` | Inicia o modo interativo. |
| `--std <caminho>` | Diretório da biblioteca padrão (padrão: `lib/stdlib`). |
| `--root <caminho>` | Raiz usada pelo gerenciador de módulos para descobrir arquivos `.exl`. |
| `--compile` | Seleciona o backend de compilação. **Ainda não implementado:** o `Backend.CodeGen` é um esboço e sempre retorna `:dummy_result`. |
| `--target <alvo>` | Reservada para o modo de compilação. Atualmente sem efeito. |

Se mais de um modo for informado, a precedência é `--repl`, `--eval` e arquivo. O resultado é impresso como `=> <valor>` e os erros como `Compiler Error: <detalhes>`.

No REPL, `def`, `def-macro` e `import` persistem entre as linhas, e expressões com delimitadores abertos continuam na linha seguinte:

```text
REPL>(import Ast as ast)
=> nil
REPL>(ast/id :val)
=> %Core.AST.Identifier{name: :val, meta: %{}}
```

---

## A linguagem em resumo

```lisp
;; Funções: defn é uma macro do Prelude
(defn fatorial [n]
  (if (<= n 1) 1 (* n (fatorial (- n 1)))))

(defn cabeca-e-cauda [x | resto] [x resto])   ; parâmetro variádico

;; Tipos e assinaturas (a spec vem antes do def)
(def-type Status (U :ok :erro))
(def-type Caixa (forall [T] {:conteudo T}))

(spec soma (forall [(A Num)] (-> [A A] A)))   ; A limitado a Num
(def soma (fn [a b] (+ a b)))

;; Reflexão de tipos
(instance-of? 42 Num)                         ; => :true
(def x (if :true 1 "a"))
(typecase x (case Int n (+ n 1)) (case Str s s))

;; Macros
(def-macro when [condicao corpo]
  (quote (if (unquote condicao) (unquote corpo) :nil)))

;; FFI: (_ffi :modulo :funcao aridade)
(def maiusculas (_ffi :Elixir.String :upcase 1))
```

Detalhes úteis: apenas `:false` e `:nil` são falsos; `/` é divisão inteira; os operadores aritméticos e de comparação recebem exatamente dois argumentos.

### Módulos

```lisp
(def-module Math
  (spec soma (-> [Num Num] Num))
  (def soma (fn [a b] (+ a b))))

(import Math)                ; nomes sem prefixo
(import Math as m)           ; nomes com prefixo: (m/soma 1 2)
```

- **`.exl`** é um módulo. A raiz do projeto é o diretório com um arquivo `.exil` (ou `--root`), e o nome vem do caminho: `std/math_utils.exl` vira `Std/MathUtils`. Importa-se por nome.
- **`.exls`** é um script. Não precisa de raiz e importa por caminho relativo: `(import "./util.exls")`.

Dependências circulares entre módulos são rejeitadas.

### Biblioteca padrão

- `lib/stdlib/prelude.exl`: carregado antes de qualquer programa. Define `Bool`, `Num`, `list`, os operadores, `not`, `type-of`, `defn` e `instance-of?`.
- `lib/stdlib/ast.exl`: módulo `Ast`, com construtores, predicados e acessores de nós da AST para uso em macros.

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

```text
.
├── lib/
│   ├── backend/       # Interpreter e CodeGen (CodeGen e beam/ ainda são esboços)
│   ├── core/          # AST, ambientes (Env, RuntimeEnv) e sistema de tipos (Type)
│   ├── midfield/      # Módulos, macros, desugar e verificação de tipos
│   ├── parser/        # Lexer e analisador sintático
│   ├── stdlib/        # Biblioteca padrão (prelude.exl e ast.exl)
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

Cada diretório de `lib/` tem um `README.md` próprio descrevendo sua responsabilidade.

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
| `generic_constraint_error.exl` | `(spec comparar (forall [T] (-> [T T] Bool)))` chamada com `Int` e `Str`, violando a variável de tipo `T`. |
| `structural_type_mismatch.exl` | Mapa sem o campo `:nome` exigido pelo tipo `Usuario`. |
| `unbound_identifier.exl` | Uso de um identificador não declarado. |
| `union_type_mismatch.exl` | `:cancelado` passado onde se espera `(U :ativo :inativo)`. |
| `wrong_argument_type.exl` | `Str` passada onde se espera `Int`. |
| `wrong_return_type.exl` | Função declarada com retorno `Int` que retorna `Str`. |

Para ver a rejeição, rode por exemplo `./exil samples/errors/arity_mismatch.exl`.

---

## Testes e CI

```bash
mix test
```

A suíte cobre lexer, parser, core, módulos, macros, desugar, verificador de tipos, interpretador, biblioteca padrão e pipeline. O workflow de CI (GitHub Actions) roda a cada push e pull request para `main`/`master`: verificação de formatação (`mix format --check-formatted`), compilação sem warnings, testes e build do executável.

---

## Estado do projeto

Parser, módulos, macros, verificador de tipos, interpretador, REPL e FFI estão funcionando. O backend de compilação (`Backend.CodeGen` e `Backend.Beam.*`) ainda é um esboço, então `--compile` não gera código.
