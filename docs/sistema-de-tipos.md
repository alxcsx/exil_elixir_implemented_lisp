# Guia do Sistema de Tipos do Exil

Este guia descreve o sistema de tipos atual do **Exil** com exemplos executáveis e saídas reais obtidas com `./exil` (gerado via `MIX_OS_CONCURRENCY_LOCK=0 mix escript.build`).

Para a especificação técnica (§1–§13), consulte [`docs/especificacao.md`](especificacao.md). Para o diagnóstico histórico que motivou a revisão, veja [`docs/relatorio-sistema-de-tipos.md`](relatorio-sistema-de-tipos.md).

---

## 1. Visão geral e tipos básicos

Exil verifica a tipagem estática estrutural antes da execução.

- **Primitivos:** `Int`, `Float`, `Str`, `Symbol`, `Unknown` (topo) e `Never` (fundo).
- **Símbolos literais:** `:true`, `:false`, `:ok`, etc. No prelúdio, `Bool` é `(U :true :false)` e `Num` é `(U Int Float)`. Os operadores `/` e `**` aceitam somente `Int`.
- **Coleções e estruturas:** `(List T)`, `[T1 T2 ...]`, `{:chave Tipo ...}` (subtipagem estrutural por largura: campos extras são aceitos).
- **Combinadores:** união `(U T1 T2 ...)`, interseção `(& T1 T2 ...)` e aliases/tipos parametrizados com `def-type` e `forall`.
- **Funções:** `(-> [A B] R)` e polimorfismo paramétrico de posto 1 com `forall`.

Exemplo ([`samples/types.exl`](../samples/types.exl)):

```lisp
(def-type Localizavel {:x Int :y Int})
(def-type Colorivel {:cor Str})
(def-type PontoColorido (& Localizavel Colorivel))

(spec renderizar-ponto (-> [PontoColorido] Str))
(def renderizar-ponto (fn [p] "ponto renderizado com sucesso"))

;; Mapa com campos extras é subtipo de {:x Int :y Int}
(<: {:x Int :y Int :z Int} {:x Int :y Int})
(renderizar-ponto {:x 10 :y 20 :cor "vermelho"})
```

Erro real ao violar um tipo estrutural ([`samples/errors/structural_type_mismatch.exl`](../samples/errors/structural_type_mismatch.exl)):

```text
Compiler Error: ".../samples/errors/structural_type_mismatch.exl: argumento de greet tem tipo {:id Int}, esperado {:id Int :name Str} na linha 13"
```

---

## 2. Estreitamento de `Unknown`

Todo tipo é subtipo de `Unknown`. Para usar um valor `Unknown` onde se espera um
tipo concreto, estreite-o com `is?`, `switch` ou `assert`. A FFI sem `spec`
retorna `Unknown`.

Exemplo executável ([`samples/unknown_narrowing.exl`](../samples/unknown_narrowing.exl)):

```lisp
;; Estreita a saída de uma FFI sem spec e um valor anotado como Unknown.
(def external ((_ffi :erlang :byte_size 1) "Exil"))

(spec value Unknown)
(def value 6)

[(switch external (case [Int n] (+ n 1)) (else 0))
 (if (is? value Int) (+ value 1) 0)]
 ;; => {5, 7}
```

A [divisão sem estreitamento](../samples/errors/unknown_without_narrowing.exl) e a
[chamada de um valor Unknown](../samples/errors/calling_unknown.exl) também são
rejeitadas na compilação.

```text
Compiler Error: ".../samples/errors/unknown_without_narrowing.exl: argumento de / tem tipo Unknown, esperado Int na linha 4"
Compiler Error: ".../samples/errors/calling_unknown.exl: valor do tipo Unknown não pode ser chamado na linha 4"
```

Uma opção futura para chamar por símbolos é `(call :Module :fn args...)`.
A forma ainda não foi implementada.

---

## 3. Inferência de ordem superior, `Never` e recursão

### Inferência de funções de ordem superior

Parâmetros sem anotação recebem variáveis de inferência com limites inferiores e superiores, resolvidas por restrições (`Core.Infer`) e generalizadas no `def`.

*(Nota histórica: uma versão intermediária do novo verificador regrediu a inferência de funções de ordem superior em relação à `master`, rejeitando combinadores como `apply`, `compose` e `twice` sem `spec`; a regressão foi corrigida com inferência baseada em restrições.)*

Exemplo executável:

```lisp
(def apply (fn [f x] (f x)))
(def compose (fn [f g] (fn [x] (f (g x)))))
(def twice (fn [f x] (f (f x))))
(def n-times (fn [f n x] (if (== n 0) x (n-times f (- n 1) (f x)))))
[(apply (fn [n] (+ n 1)) 1)
 (apply (fn [s] s) "oi")
 ((compose (fn [n] (+ n 1)) (fn [n] (* n 2))) 3)
 (twice (fn [n] (+ n 1)) 1)
 (n-times (fn [n] (* n 2)) 3 1)]
;; => {2, "oi", 7, 3, 8}
```

Erro real ao compor funções incompatíveis:

```lisp
(def compose (fn [f g] (fn [x] (f (g x)))))
((compose (fn [n] (+ n 1)) (fn [n] "texto")) 1)
```

```text
Compiler Error: ".../ho_mismatch.exl: argumento de compose tem tipo (-> [A] Str), esperado (-> [A] (U Int Float)) para o parâmetro g na linha 2"
```

### `Never`, `panic`, `absurd` e recursão

- `Never` é o tipo vazio (`Never <: T` para todo `T`; `(U)` equivale a `Never`; `(U Never T) = T`).
- `(panic msg)` (função do prelúdio, `Str -> Never`) interrompe a execução; `(absurd expr)` (`Never -> Never`) exige prova estática de que `expr` é `Never`.
- Recursão sem `spec` infere o retorno por restrições e rejeita definições cujo corpo viola os usos recursivos.
- Recursão mútua no mesmo módulo funciona com `spec` explícita em ambas as funções, desde que nenhuma expressão de topo invoque uma função antes que as definições das quais ela depende existam.

Exemplo executável ([`samples/never_and_recursion.exl`](../samples/never_and_recursion.exl)):

```lisp
(def factorial (fn [n] (if (== n 0) 1 (* n (factorial (- n 1))))))
(def safe (fn [n] (if (== n 0) (panic "zero") n)))
[(factorial 5) (safe 2)]
;; => {120, 2}
```

### Erros reais

**`absurd` com valor alcançável** ([`samples/errors/never_absurd.exl`](../samples/errors/never_absurd.exl)):

```text
Compiler Error: ".../samples/errors/never_absurd.exl: argumento de absurd: esperado Never; tipos restantes: Int na linha 2"
```

**Recursão com retorno incompatível** ([`samples/errors/audit_recursion.exl`](../samples/errors/audit_recursion.exl)):

```text
Compiler Error: ".../samples/errors/audit_recursion.exl: definição recursiva incompatível: Str não é subtipo de Int na linha 2"
```

**Chamada antecipada a função com dependência ainda não definida** ([`samples/errors/forward_function_before_definition.exl`](../samples/errors/forward_function_before_definition.exl)):

```lisp
;; Erro esperado: even? depende de odd?, ainda não definido no momento da chamada.
(spec even? (-> [Int] Bool))
(spec odd? (-> [Int] Bool))
(def even? (fn [n] (if (== n 0) :true (odd? (- n 1)))))
(even? 2)
(def odd? (fn [n] (if (== n 0) :false (even? (- n 1)))))
```

```text
Compiler Error: ".../samples/errors/forward_function_before_definition.exl: even? depende de odd?, que ainda não foi definido, na linha 5"
```

---

## 4. Sobrecarga e genéricos limitados (`forall`)

### Chamabilidade e sobrecarga

- Uma `spec` repetida substitui a anterior. `def-overload`, do módulo `Extra`, gera uma `spec` com `&` e um corpo que testa os tipos dos argumentos. As cláusulas têm a mesma aridade.
- `Type/prev` resolve o nome `prev` no módulo embutido `Type`. Um alias pode referir-se ao mesmo vínculo, como `Earlier/prev` após `(import Type as Earlier)`.
- Para aridade 1, `(& (-> [Int] Int) (-> [Float] Float)) <: (-> [Num] Num)` é verdadeiro e aceita argumentos `(U Int Float)`. Já `(U (-> [Int] Int) (-> [Float] Float)) <: (-> [Num] Num)` é falso.
- Parâmetro sem anotação usado com tipos concretos incompatíveis gera erro citando as duas linhas.

Exemplo executável ([`samples/overload.exl`](../samples/overload.exl)):

```lisp
(import Extra)

(def-overload identity
  ((-> [Int] Int) [number] number)
  ((-> [Str] Str) [text] text))

(spec other (& (-> [Int] Int) (-> [Str] Str)))
(def other (fn [x] x))

[(identity 42) (identity "oi") (other 7) (other "exil")]
;; => {42, "oi", 7, "exil"}
```

Erros reais:

```text
;; samples/errors/conflicting_parameter.exl
Compiler Error: ".../samples/errors/conflicting_parameter.exl: chamadas incompatíveis do parâmetro g: [Int] na linha 2 e [Str] na linha 2"

;; samples/errors/overload_arity.exl
Compiler Error: "ramos de def-overload devem ter a mesma aridade na linha 2 (na expansão de def-overload)"
```

### Genéricos limitados (`forall`)

- Variáveis de `forall` aceitam limite superior, como `(forall [(A Int)] (-> [(List A)] Int))`, e `def` sem `spec` generaliza preservando esses limites.
- No corpo, variáveis de `forall` são **rígidas**: nunca viram `Unknown` e não podem ser chamadas mesmo dentro de `fn` aninhadas.
- Variável sem solução no uso vira `Never` se aparecer só em posição covariante do retorno; caso contrário, é erro.

Exemplo executável ([`samples/generics.exl`](../samples/generics.exl)):

```lisp
(import List)
(spec identity (forall [A] (-> [A] A)))
(def identity (fn [x] x))

(spec count-int (forall [(A Int)] (-> [(List A)] Int)))
(def count-int (fn [xs] 1))

(def use-list (fn [xs] (count-int xs)))
[(identity 42) (identity "oi") (use-list (list 1 2))]
;; => {42, "oi", 1}
```

Erros reais:

```text
;; samples/errors/audit_generic_bound.exl
Compiler Error: ".../samples/errors/audit_generic_bound.exl: argumento de bad tem tipo (List Str), esperado (List Int) para o parâmetro x na linha 5"

;; samples/errors/audit_rigid_variable.exl
Compiler Error: ".../samples/errors/audit_rigid_variable.exl: valor do tipo A não pode ser chamado na linha 3"

;; variável sem solução em posição não covariante: (spec consume (forall [A] (-> [Int] (-> [A] Int))))
Compiler Error: ".../unsolved_non_covariant.exl: variável de tipo sem solução no retorno de consume na linha 3"
```

---

## 5. Estreitamento com `is?`, `type-of`, `Narrows`, `assert` e `switch`

- `is?` é uma macro do prelúdio que expande para `(Prelude/matches-type? valor (type-of T))`.
- `(type-of T)` converte sintaxe de tipo em descritor no escopo do chamador. `(get-type expr)`, do módulo `Reflection`, descreve o valor que a expressão produz em execução.
- `Prelude/matches-type?` possui a assinatura confiada `(-> [Unknown Unknown] (Narrows 0 1))`: o verificador sabe que, se o resultado for verdadeiro, o argumento `0` tem o tipo descrito no argumento `1` (e, no ramo falso, o tipo é subtraído). **Apenas o `Prelude` embutido pode declarar `Narrows`.**
- Tipos testáveis em `is?`: `Int`, `Float`, `Str`, `Symbol`, `List`, `Tuple`, `Map`, símbolo literal, listas, tuplas, mapas e uniões de tipos testáveis, aliases recursivos testáveis e funções. Em funções, o teste só observa a aridade. A partir de `Unknown` ele produz `(-> [Never ...] Unknown)`, sem habilitar a passagem de argumentos. `Unknown`, `Never`, interseções e variáveis de tipo não são testáveis diretamente.
- `(assert cond msg)`, do módulo `Extra`, expande para `if` + `Prelude/panic` e estreita o identificador nas expressões seguintes.
- `(switch valor (case [T padrão] corpo...) ...)` expande para `if` + `is?` + `let`. Sem `else`, verifica exaustividade via `(as tmp (U ...))` e termina em `absurd`; com `else`, usa `(else corpo...)` como ramo final.

Exemplo executável ([`samples/narrowing.exl`](../samples/narrowing.exl)):

```lisp
(spec describe (-> [(U Int Str)] (U Int Str)))
(def describe (fn [x] (if (is? x Int) (+ x 1) x)))

(def add-one (fn [x] (assert (is? x Int) "esperava Int") (+ x 1)))

(def value (if :true 2 "texto"))
[(describe 4)
 (add-one 6)
 (switch value (case [Int n] (+ n 1)) (case [Str s] s))]
;; => {5, 7, 3}
```

### Ascrição e padrões

`(as expr T)` checa a subtipagem em compilação e usa `T` como tipo da expressão.
A expressão mantém seu valor em execução e o compilador não emite cast nem teste.
Por exemplo, `(as (as 42 Unknown) Int)` é rejeitado. Use `is?` ou `switch`
para estabelecer o tipo concreto.

`let` também aceita padrões de tupla e mapa aninhados, com `_` para descartar
valores. A aridade ou as chaves precisam estar garantidas pelo tipo estático,
inclusive em cada membro de uma união. Em `switch`, primeiro ocorre o teste
do tipo do ramo e depois a desestruturação do valor estreitado.

```lisp
(let [[n {:label text}] [42 {:label "ok"}]]
  [(as n Num) text])
;; => {42, "ok"}
```

A [amostra recursiva](../samples/recursive_types.exl) usa padrões de mapa nos
ramos que já distinguem uma folha de um nó.

### Erros reais

**Tipo não testável em `is?`** ([`samples/errors/is_untestable_type.exl`](../samples/errors/is_untestable_type.exl)):

```text
Compiler Error: ".../samples/errors/is_untestable_type.exl: tipo não testável: Unknown na linha 2 (na expansão de is?)"
```

**`switch` incompleto** ([`samples/errors/incomplete_switch.exl`](../samples/errors/incomplete_switch.exl)):

```text
Compiler Error: ".../samples/errors/incomplete_switch.exl: as exige Int, recebeu (U Int Str); tipos restantes: Str na linha 3 (na expansão de switch)"
```

**Tentativa de declarar `Narrows` fora do `Prelude`:**

```lisp
(spec my-check (-> [Unknown Unknown] (Narrows 0 1)))
(def my-check (fn [x t] :true))
```

```text
Compiler Error: "assinatura de predicado inválida ou fora do Prelude na linha 1"
```

---

## 6. FFI: `_ffi` e `_unsafe_ffi`

Não há proibição especial contra FFI sem `spec`: sem assinatura, ambas retornam `Unknown`, de modo que o próprio sistema de tipos exige estreitamento antes de usar o valor. Ambas funcionam também dentro de corpos de macros (que passam pelo `Midfield.Check.TypeChecker`).

| Forma | Sem `spec` | Com `spec` | Guardas em execução |
|---|---|---|---|
| `_ffi` (forma do núcleo) | `(-> [Unknown ...] Unknown)` | usa a assinatura | **sim** (verifica retorno, estruturas aninhadas e callbacks com aridade real) |
| `_unsafe_ffi` (primitiva do núcleo) | `(-> [Unknown ...] Unknown)` | assinatura **confiada** | **não** (erros de contrato podem surgir mais adiante) |

Exemplo executável ([`samples/safe_ffi.exl`](../samples/safe_ffi.exl) e [`samples/ffi_in_macro.exl`](../samples/ffi_in_macro.exl)):

```lisp
(import List)
(spec size (-> [Str] Int))
(def size (_ffi :erlang :byte_size 1))

(spec map-list (-> [(-> [Int] Int) (List Int)] (List Int)))
(def map-list (_ffi :lists :map 2))

[(size "exil") (map-list (fn [n] (+ n 1)) (list 1 2 3))]
;; => {4, [2, 3, 4]}
```

```lisp
;; Em macro: _ffi verifica a fronteira na expansão; _unsafe_ffi confia na spec
(spec size (-> [Str] Int))
(def size (_ffi :erlang :byte_size 1))
(def-macro bytes [literal]
  (let [text ((_ffi :Elixir.Core.AST :node_value 1) literal)]
    (if (is? text Str) (size text) 0)))

(spec absolute (-> [Int] Int))
(def absolute (_unsafe_ffi :erlang :abs 1))

(+ (bytes "abc") (absolute -2))
;; => 5
```

### Erros reais

**Usar retorno `Unknown` de `_ffi` sem `spec` nem estreitamento** ([`samples/errors/ffi_unknown_without_narrowing.exl`](../samples/errors/ffi_unknown_without_narrowing.exl)):

```text
Compiler Error: ".../samples/errors/ffi_unknown_without_narrowing.exl: argumento de + tem tipo Unknown, esperado (U Int Float) na linha 2"
```

**Mesma regra dentro de corpo de macro** ([`samples/errors/ffi_unknown_in_macro.exl`](../samples/errors/ffi_unknown_in_macro.exl)):

```text
Compiler Error: "argumento de + tem tipo Unknown, esperado (U Int Float) na linha 2 (no corpo de bytes)"
```

**Violação da `spec` na fronteira FFI em execução** ([`samples/errors/ffi_boundary.exl`](../samples/errors/ffi_boundary.exl)):

```text
Compiler Error: "erro de fronteira em size: esperado Str, recebido 3"
```

---

## 7. Núcleo mínimo e o `Prelude` como base confiável

Para reduzir formas especiais no compilador e no runtime, grande parte dos recursos vive em [`lib/stdlib/prelude.exl`](../lib/stdlib/prelude.exl), que atua como a **base confiável** (*trusted computing base*) da linguagem — por exemplo, é o único módulo autorizado a declarar `(Narrows ...)` e a envolver `_unsafe_ffi` nas operações padrão.

| Forma | Onde fica | Motivo |
|---|---|---|
| `_unsafe_ffi` | Núcleo | Acesso primitivo a funções Elixir/Erlang; sem `spec`, expõe `Unknown`. |
| `if` | Núcleo | Avalia apenas um ramo e propaga o estreitamento (`Narrows`) nos ramos e continuações. |
| `fn`, `let`, `def` | Núcleo | Criam escopos e vínculos. `let` também desestrutura; `fn` cria fechamentos. |
| `spec`, `def-type`, `forall`, `->`, `U`, `&` | Compilação | Elaboram anotações, aliases, limites e sobrecargas antes da execução. |
| `type-of` | Compilação | Resolve a sintaxe de tipo no escopo do chamador em um descritor para `matches-type?`. |
| `as` | Compilação | Verifica a relação de subtipagem e atribui o tipo indicado ao resultado. |
| `get-type` | `Reflection` (função) | Descreve o tipo do valor observado em execução. |
| `gensym` | `Prelude` (função) | Cria um identificador único para uso na expansão de macros. |
| `<:` | Compilação | Resolve tipos/valores e dobra comparações estáticas (com avaliação em execução quando necessário). |
| `def-module`, `import` | Compilação | Organizam módulos e dependências. |
| `def-macro`, `quote`, `unquote`, `unquote-splicing` | Expansão | Manipulam sintaxe não avaliada; corpos de macro são verificados pelo `TypeChecker`. |
| `panic`, `absurd` | `Prelude` (funções) | `panic : Str -> Never` via `_unsafe_ffi`; `absurd : Never -> Never`. |
| `is?` | `Prelude` (macro) | Expande para `Prelude/matches-type?` (com assinatura confiada `(Narrows 0 1)`) + `type-of`. |
| `_ffi` | Núcleo | Verifica a fronteira FFI conforme a assinatura. |
| `switch`, `defn` | `Prelude` (macros) | Compostas sobre `if`, `is?`, `let` e `absurd`. |
| `assert`, `def-overload` | `Extra` (macros) | `assert` valida condições em execução; `def-overload` gera `spec` com `&` e despacho por `is?`. |
| `not`, `**` | `Extra` (funções) | Negação booleana e exponenciação inteira (`Int -> Int -> Int`). |
| `instance-of?` | `Reflection` (macro) | Verifica em execução se `(<: (Reflection/get-type val) target-type)`. |
| `list`, `head`, `tail`, `length`, `append` | `List` (funções) | Constroem e manipulam listas. |

---

## 8. Inspeção de macros e erros de expansão

O CLI e o REPL permitem inspecionar o código expandido **sem executar** as expressões do programa:

- `--expand-1`: expande apenas um nível de macro.
- `--expand`: expande todas as macros completamente.
- `--expand --typed`: executa também o `TypeChecker` e exibe as formas executáveis após a verificação, omitindo `spec`.
- No REPL (`./exil --repl`): `:expand-1 <expr>` e `:expand <expr>` usam o ambiente atual.

Exemplos reais verificados com `./exil`:

```text
$ ./exil --expand-1 -e '(def-macro checked [x] (quote (assert (is? (unquote x) Int) "esperava Int"))) (checked 8)'
(assert (is? 8 Int) "esperava Int")

$ ./exil --expand -e '(def-macro checked [x] (quote (assert (is? (unquote x) Int) "esperava Int"))) (checked 8)'
(if (Prelude/matches-type? 8 (type-of Int)) :true (panic "esperava Int"))

$ ./exil --expand --typed -e '(spec input Unknown) (def input 8) (if (is? input Int) (/ input 2) 0)'
(def input 8)
(if (Prelude/matches-type? input (type-of Int)) (/ input 2) 0)
```

Também há demonstração completa em [`samples/macro_inspection.exl`](../samples/macro_inspection.exl).

### Macros em declarações de tipo

As formas de `def-type` e `spec` passam pela expansão antes da checagem. A
[amostra de macros de tipo](../samples/type_macros.exl) usa `Pair`, `Optional` e
`Vec3` para montar anotações. Também mostra uma macro que gera um `def-type`
completo. Uma macro que introduz um vínculo temporário pode usar `(gensym)`
para evitar colisões de nomes.

### Erros reais em macros

```text
;; erro de tipo no código expandido: (def-macro add-one [x] (quote (+ (unquote x) 1))) (add-one "texto")
Compiler Error: ".../macro_type_error.exl: argumento de + tem tipo Str, esperado (U Int Float) na linha 2 (na expansão de add-one)"

;; samples/errors/macro_error.exl
Compiler Error: "problema da macro na linha 3 (na expansão de fail)"

;; retorno que não é AST: (def-macro bad [] ((_unsafe_ffi :erlang :self 0))) (bad)
Compiler Error: "macro retornou um valor que não é AST na linha 3 (na expansão de bad)"
```

---

## 9. Verificação de solidez (*soundness*) e limitações conhecidas

### Como a solidez foi verificada

**A solidez do sistema de tipos não é provada formalmente.**

A validação foi empírica, por meio de **quatro rodadas independentes de auditoria adversarial** e testes de regressão:

1. **Rodada 1:** encontrou 8 defeitos de solidez e fronteira (retorno recursivo sem conferência, chamadas a uniões/variáveis, parâmetros inferidos sem restrição, perda de limites em `forall`, aridade de `_ffi` em `typecase`, `_ffi` sem guardas e callbacks quebrados, operadores parciais e vazamento de imports). Todos corrigidos.
2. **Rodada 2:** encontrou 3 brechas adicionais (união de tipos mutuamente subtipos colapsando para `Never`, variável rígida de `forall` chamável dentro de `fn` aninhada e funções retornadas pela FFI aninhadas em `List`/`Tuple`/`Map`/`Union` sem invólucro). Todas corrigidas.
3. **Rodada 3:** após a inferência por restrições e núcleo mínimo, encontrou 1 falha crítica (`is?` colapsando parâmetros inferidos para `Never`) e sobre-rejeições (`switch` em parâmetro inferido, recursão mútua com `spec`). Todas corrigidas.
4. **Rodada 4:** após liberar referências antecipadas com `spec` e inspeção de macros, encontrou 1 falha em tempo de execução ao chamar no topo uma função que dependia de outra ainda não definida. Corrigida com rejeição estática na compilação.

O fato de **todas as 4 rodadas** terem encontrado brechas reforça que o sistema foi endurecido empiricamente, não provado. Cada achado virou caso de regressão em `samples/errors/` e `test/samples_test.exs`.

### Erros permitidos em execução

Mesmo em um programa bem tipado, podem ocorrer em tempo de execução:

- divisão por zero (`/` com divisor `0`);
- domínio de operadores parciais (como `(** 2 -1)`);
- chamadas a `panic` ou falha de `assert`;
- erro de fronteira na FFI (`_ffi`) ou quebra de contrato em `_unsafe_ffi`;
- exceções lançadas pelo código Elixir/Erlang externo;
- falta de recursos do ambiente.

### Limitações conhecidas

- **Sem prova formal de solidez:** novas brechas podem existir.
- **Artefatos BEAM:** `--compile --target DIR` grava `.beam` exportando `init/1`; o chamador fornece o ambiente Exil com Prelude e imports inicializados e precisa de `Backend.Runtime` na BEAM.
- **Sessões longas (REPL/macros):** módulos/átomos persistentes gerados pelo `Backend.Compiler` são limitados a 4096 versões na VM.
- **`Narrows` restrito ao `Prelude`:** módulos de usuário não podem declarar predicados de estreitamento próprios.
- **Regra de referências antecipadas:** recursão mútua entre `fn` com `spec` é aceita, mas qualquer chamada de topo antes que todas as definições dependentes existam é erro de compilação.
- **Callbacks FFI até aridade 254:** a conversão para funções nativas da BEAM cobre aridades `0..254`; aridade `255` não é suportada.
- **Retorno genérico em `_ffi`:** verificado apenas contra o limite da variável de tipo (não prova identidade com o tipo concreto recebido nos argumentos).
- **Estreitamento em `is?`/`assert`:** atua apenas sobre identificadores simples (não expressões compostas) e aceita tipos testáveis (incluindo tipos recursivos e uniões cujos membros sejam todos testáveis; rejeita `Unknown`, `Never`, interseções ou variáveis de tipo diretamente).
- **Tipos recursivos:** `def-type` é recursivo por padrão com checagem de contratividade (autorreferência sob mapa, tupla, `List` ou `->`) e subtipagem coindutiva; não há recursão mútua entre `def-type`, tipos sem valor finito (como `{:next T}`) são aceitos, e fechamentos mantêm o vínculo visto na definição (sombreamento posicional com `Type/prev`).
- **Interseção de funções com aridade > 1:** subtipagem usa a regra conservadora (algum membro sozinho precisa ser subtipo).
- **Polimorfismo de posto 1:** `forall` só é aceito no topo da assinatura.
- **Aliases com função em `switch` sem `else`:** a macro `switch` apaga parâmetros/retornos de `(-> ...)` para `(-> [Never ...] Unknown)` apenas quando escritos na forma sintática `(-> ...)`; um alias `def-type` que esconda uma função permanece opaco para a macro, então `as` exige o tipo original do alias (não basta compatibilidade só de aridade). Use `(-> ...)` diretamente ou `(else ...)`.
