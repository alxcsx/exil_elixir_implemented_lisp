# Exil

**Exil** (*Elixir Implemented Lisp*) é um compilador para um dialeto LISP estaticamente tipado sobre a BEAM, implementado em Elixir. Os programas são escritos em arquivos `.exl`, usam sintaxe de S-expressions e passam por verificação estática de tipos antes de serem compilados e executados.

Projeto desenvolvido na disciplina de Compiladores do Centro de Informática (CIn) da Universidade Federal de Pernambuco (UFPE).

**Integrantes:** Alexandre Candido, Giovanna Silva, João Pedro Barreto, Leonardo Moreira.

---

## Recursos

- **Básico:** inteiros, decimais, strings, operadores aritméticos e de comparação, `not`, `if` e `let`. `/` e `**` aceitam apenas `Int`.
- **Tipos:** `def-type` com aliases, `Unknown` (topo), `Dynamic` (tipagem gradual verificada), `Never` (fundo), uniões (`U`), tipos estruturais de mapa, interseções (`&`) e tipos parametrizados.
- **Assinaturas e inferência:** `spec` com genéricos limitados (`forall`), sobrecarga via `&` ou múltiplas `spec`, inferência de funções de ordem superior baseada em restrições (`Core.Infer`), recursão mútua com `spec` e listas tipadas.
- **Subtipagem e estreitamento:** operador `<:`, predicado `is?` (sobre `Prelude/matches-type?`, `_type` e `Narrows`), `assert`, `type-case` (exaustivo ou com `else`), `panic`, `absurd` e `instance-of?`.
- **Funções** (`fn`, `defn`), **recursão**, **macros** (com verificação de tipos no corpo, rastreamento de linha na expansão, `macro-error` e inspeção via `--expand`), **módulos** (`def-module`, `import`) e **FFI** com Elixir/Erlang (`_ffi` com checagem de fronteira e `_unsafe_ffi` confiada).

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

## Documentação

- [`docs/sistema-de-tipos.md`](docs/sistema-de-tipos.md) — guia do sistema de tipos com exemplos executáveis, mensagens de erro reais, `Unknown` vs `Dynamic`, núcleo mínimo, inspeção de macros, histórico das auditorias e limitações conhecidas.
- [`docs/especificacao.md`](docs/especificacao.md) — especificação das regras implementadas (§1–§12).
- [`docs/relatorio-sistema-de-tipos.md`](docs/relatorio-sistema-de-tipos.md) — diagnóstico histórico e opções de projeto que motivaram a revisão.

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
./exil samples/basics.exl            # executa um arquivo
./exil -e "(+ 10 32)"                # avalia uma expressão
./exil --repl                        # modo interativo (:expand, :expand-1, :q para sair)
./exil --expand samples/macro_inspection.exl         # expande macros sem executar
./exil --expand-1 -e '(assert (is? 8 Int) "Int")'    # expande um nível
./exil --expand --typed -e '(spec x Dynamic) (def x 8) (/ x 2)'  # mostra checagens graduais inseridas
```

Exemplo de saída:

```text
$ ./exil samples/basics.exl
=> {15, 12, 42, 25, 256, "igual", 50}

$ ./exil samples/errors/arity_mismatch.exl
Compiler Error: "/Users/.../samples/errors/arity_mismatch.exl: add espera 2 argumento(s), recebeu 3 na linha 11"
```

| Opção | Descrição |
| :--- | :--- |
| `-e`, `--eval <código>` | Avalia o código informado (ou expande, quando combinado com `--expand`/`--expand-1`). |
| `--repl` | Inicia o modo interativo (suporta `:expand <expr>`, `:expand-1 <expr>` e `:q`). |
| `--expand` | Expande macros completamente e imprime o código Exil resultante, sem executar. |
| `--expand-1` | Expande apenas um nível de macro e imprime o código resultante, sem executar. |
| `--typed` | Usado com `--expand`: executa o `TypeChecker` e mostra as checagens graduais inseridas (omite linhas `spec`). |
| `--std <caminho>` | Diretório da biblioteca padrão (padrão: `lib/stdlib`). |
| `--root <caminho>` | Repassada ao gerenciador de módulos. |
| `--compile` | Grava um arquivo `.beam` por módulo da entrada e de seus imports, sem executar as expressões do programa. |
| `--target <diretório>` | Diretório de saída para `--compile`. O padrão é o diretório atual. |
| `--emit-abstract` | Mostra o formato abstrato Erlang dos módulos de entrada, sem executá-los. |

O resultado é impresso como `=> <valor>` e os erros como `Compiler Error: <detalhes>` (ou `Erro de compilação: <detalhes>` nos modos de expansão).

A CLI e o REPL executam BEAM por padrão, inclusive ao avaliar corpos de macro.
Para inspecionar o backend ou gravar os arquivos:

```sh
./exil --emit-abstract -e '(defn increment [x] (+ x 1))'
./exil --compile --target build samples/functions.exl
```

Os arquivos `.beam` gravados por `--compile --target DIR` exportam `init/1`, que recebe o ambiente Exil com Prelude e dependências inicializadas e precisa de `Backend.Runtime` disponível na BEAM (não rodam isolados sem ele). Em sessões longas de REPL ou expansão de macros, módulos/átomos persistentes têm limite de 4096 versões na VM.

---

## Arquitetura

Cada módulo passa por seis fases, orquestradas por `Pipeline`:

```text
Código-fonte
   ▼  1. Parse        Parser.Lexer → Parser.SyntaxAnalyzer
   ▼  2. Módulos      Midfield.ModuleManager
   ▼  3. Macros       Midfield.MacroExpander
   ▼  4. Desugar      Midfield.Desugar
   ▼  5. Tipos        Midfield.TypeChecker (+ Checker.*, Call.*, Binding.*, TypeParser/SignatureParser/TypeAlias, Core.Type.*, Core.Infer, Midfield.Gradual, Midfield.RuntimeCast)
   ▼  6. Backend      Backend.Compiler → formato abstrato Erlang → BEAM
```

Antes de qualquer programa, o pipeline carrega `lib/stdlib/prelude.exl`. Esse arquivo, escrito na própria linguagem, atua como base confiável: define operadores, `panic`, `absurd`, `macro-error`, `matches-type?` (com `(Narrows 0 1)`), e macros como `is?`, `assert`, `type-case`, `defn` e `instance-of?`.

```text
.
├── docs/              # Guia do sistema de tipos, especificação e relatório histórico
├── lib/
│   ├── backend/       # Compiler e Emitter (formato abstrato Erlang → BEAM) e Runtime
│   ├── core/          # AST, tipos, inferência, formatador e ambientes
│   ├── midfield/      # Módulos, macros, desugar, type-case, gradual/narrow e verificação de tipos
│   ├── parser/        # Lexer e analisador sintático
│   ├── stdlib/        # Biblioteca padrão (prelude.exl)
│   ├── cli.ex         # Interface de linha de comando
│   ├── parser.ex      # Ponto de entrada do parser
│   ├── pipeline.ex    # Orquestra as fases e inspeção de macros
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
| `gradual.exl` | `Unknown` (com estreitamento) e `Dynamic` (com conversões verificadas). |
| `higher_order.exl` | Funções de ordem superior com tipagem estática. |
| `never_and_recursion.exl` | `Never`, `panic` e inferência recursiva. |
| `overload.exl` | Sobrecarga de funções com múltiplas `spec` e `&`. |
| `generics.exl` | Polimorfismo paramétrico e propagação de limites com `forall`. |
| `narrowing.exl` | Estreitamento de tipos com `is?`, `assert` e `type-case`. |
| `recursive_types.exl` | Tipos recursivos (`IntList` e `IntTree`) com `type-case` e acessores FFI. |
| `safe_ffi.exl` | FFI com `spec`, checagem de fronteira e callbacks com aridade real. |
| `ffi_in_macro.exl` | `_ffi` verificada em corpo de macro e `_unsafe_ffi` confiada. |
| `macro_errors.exl` | Expansão de macros com rastreamento de linha. |
| `macro_inspection.exl` | Demonstração para `--expand`, `--expand-1` e `--expand --typed`. |
| `functions.exl` | Funções, closures e escopos com tipagem estática. |
| `recursion.exl` | Algoritmos recursivos com `spec`. |
| `data_structures.exl` | Listas, tuplas e mapas tipados. |
| `macros.exl` | Metaprogramação e macros. |
| `modules.exl` | Módulos, importação e funções tipadas. |
| `parity.exl` | Paridade com módulos e recursão mútua tipada. |
| `ffi.exl` | Interoperabilidade com Elixir e Erlang. |

A pasta `samples/errors/` reúne programas inválidos que devem ser rejeitados (verificados automaticamente em `test/samples_test.exs`):

| Arquivo | Erro |
| :--- | :--- |
| `arity_mismatch.exl` | Função de 2 parâmetros chamada com 3 argumentos. |
| `calling_non_function.exl` | Tentativa de chamar um `Int` como se fosse função. |
| `calling_unknown.exl` | Tentativa de chamar um valor do tipo `Unknown`. |
| `removed_any.exl` | Uso de `Any`, removido em favor de `Unknown`/`Dynamic`. |
| `gradual_conversion.exl` | Falha de conversão gradual de `Dynamic` para `Int` em execução. |
| `circular_dependency.exl` | Módulos `Even` e `Odd` que se importam mutuamente. |
| `forward_function_before_definition.exl` | Chamada de topo antes que a função dependente seja definida. |
| `generic_constraint_error.exl` | `(spec compare (forall [T] (-> [T T] Bool)))` chamada com `Int` e `Str`. |
| `structural_type_mismatch.exl` | Mapa sem o campo `:name` exigido pelo tipo `User`. |
| `unbound_identifier.exl` | Uso de um identificador não declarado. |
| `union_type_mismatch.exl` | `:cancelled` passado onde se espera `(U :active :inactive)`. |
| `wrong_argument_type.exl` | `Str` passada onde se espera `Int`. |
| `wrong_return_type.exl` | Função declarada com retorno `Int` que retorna `Str`. |
| `never_absurd.exl` | `absurd` chamado com `Int` em vez de `Never`. |
| `is_untestable_type.exl` | `is?` com tipo não testável (`Unknown`). |
| `incomplete_type_case.exl` | `type-case` sem cobrir todos os ramos da união. |
| `conflicting_parameter.exl` | Parâmetro sem anotação chamado com tipos incompatíveis. |
| `overload_arity.exl` | Múltiplas `spec` com aridades diferentes. |
| `macro_error.exl` | Erro explícito de compilação via `macro-error`. |
| `ffi_unknown_without_narrowing.exl` | Uso de retorno `Unknown` de `_ffi` sem estreitamento. |
| `ffi_unknown_in_macro.exl` | Uso de retorno `Unknown` de `_ffi` em corpo de macro sem estreitamento. |
| `unsafe_ffi_without_type.exl` | Uso de retorno `Unknown` de `_unsafe_ffi` sem `spec` nem estreitamento. |
| `ffi_boundary.exl` | Retorno externo incompatível com a `spec` na fronteira em execução. |
| `ffi_boundary_in_macro.exl` | Erro de fronteira FFI durante a expansão de macro. |
| `ffi_nested_function.exl` | Função retornada em união pela FFI violando a fronteira. |
| `audit_*.exl` | 8 casos de regressão das auditorias adversariais de solidez. |

Para ver a rejeição, rode por exemplo `./exil samples/errors/arity_mismatch.exl`.

---

## Testes

```bash
mix test
```

A suíte cobre parser, core, midfield, backend, inspeção de macros, amostras e pipeline. O workflow de CI (GitHub Actions) roda a cada push e pull request para `main`: verificação de formatação (`mix format --check-formatted`), compilação sem warnings, testes e build do executável.
