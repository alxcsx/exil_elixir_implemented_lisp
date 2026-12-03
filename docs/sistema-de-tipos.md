# Guia do Sistema de Tipos do Exil

Este guia apresenta o sistema de tipos do **Exil** com exemplos executáveis e saídas reais. Para regras formais, tabelas de chamabilidade e limites completos, veja [`docs/especificacao.md`](especificacao.md).

---

## 1. Tipos básicos e subtipagem estrutural

Mapas usam subtipagem estrutural por largura: campos extras são aceitos.

Exemplo ([`samples/types.exl`](../samples/types.exl)):

```lisp
(def-type Localizavel {:x Int :y Int})
(def-type Colorivel {:cor Str})
(def-type PontoColorido (& Localizavel Colorivel))

(spec renderizar-ponto (-> [PontoColorido] Str))
(def renderizar-ponto (fn [p] "ponto renderizado com sucesso"))

(<: {:x Int :y Int :z Int} {:x Int :y Int})
(renderizar-ponto {:x 10 :y 20 :cor "vermelho"})
```

Erro ao faltar um campo ([`samples/errors/structural_type_mismatch.exl`](../samples/errors/structural_type_mismatch.exl)):

```text
Compiler Error: ".../samples/errors/structural_type_mismatch.exl: argumento de greet tem tipo {:id Int}, esperado {:id Int :name Str} na linha 13"
```

---

## 2. `Unknown` e estreitamento

Valores `Unknown` (incluindo saídas de FFI sem `spec`) exigem estreitamento com `is?`, `switch` ou `Extra/assert` antes de operar.

Exemplo ([`samples/unknown_narrowing.exl`](../samples/unknown_narrowing.exl)):

```lisp
(def external ((_ffi :erlang :byte_size 1) "Exil"))

(spec value Unknown)
(def value 6)

[(switch external (case [Int n] (+ n 1)) (else 0))
 (if (is? value Int) (+ value 1) 0)]
;; => {5, 7}
```

Erros ao usar `Unknown` sem estreitamento ([`unknown_without_narrowing.exl`](../samples/errors/unknown_without_narrowing.exl), [`calling_unknown.exl`](../samples/errors/calling_unknown.exl)):

```text
Compiler Error: ".../samples/errors/unknown_without_narrowing.exl: argumento de / tem tipo Unknown, esperado Int na linha 4"
Compiler Error: ".../samples/errors/calling_unknown.exl: valor do tipo Unknown não pode ser chamado na linha 4"
```

---

## 3. Inferência, ordem superior, `Never` e recursão

Parâmetros sem anotação são inferidos por restrições e generalizados no `def`.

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

Erro ao compor funções incompatíveis:

```lisp
(def compose (fn [f g] (fn [x] (f (g x)))))
((compose (fn [n] (+ n 1)) (fn [n] "texto")) 1)
;; Compiler Error: "argumento de compose tem tipo (-> [A] Str), esperado (-> [A] (U Int Float)) para o parâmetro g na linha 2"
```

Recursão e `panic` ([`samples/never_and_recursion.exl`](../samples/never_and_recursion.exl)):

```lisp
(def factorial (fn [n] (if (== n 0) 1 (* n (factorial (- n 1))))))
(def safe (fn [n] (if (== n 0) (panic "zero") n)))
[(factorial 5) (safe 2)]
;; => {120, 2}
```

Erros reais em `absurd`, recursão incompatível e referência antecipada ([`never_absurd.exl`](../samples/errors/never_absurd.exl), [`audit_recursion.exl`](../samples/errors/audit_recursion.exl), [`forward_function_before_definition.exl`](../samples/errors/forward_function_before_definition.exl)):

```text
Compiler Error: ".../samples/errors/never_absurd.exl: argumento de absurd: esperado Never; tipos restantes: Int na linha 2"
Compiler Error: ".../samples/errors/audit_recursion.exl: definição recursiva incompatível: Str não é subtipo de Int na linha 2"
Compiler Error: ".../samples/errors/forward_function_before_definition.exl: even? depende de odd?, que ainda não foi definido, na linha 5"
```

---

## 4. Sobrecarga e genéricos (`forall`)

### Sobrecarga (`&` e `Extra/def-overload`)

Exemplo ([`samples/overload.exl`](../samples/overload.exl)):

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

Erros reais ([`conflicting_parameter.exl`](../samples/errors/conflicting_parameter.exl), [`overload_arity.exl`](../samples/errors/overload_arity.exl)):

```text
Compiler Error: ".../samples/errors/conflicting_parameter.exl: chamadas incompatíveis do parâmetro g: [Int] na linha 2 e [Str] na linha 2"
Compiler Error: "ramos de def-overload devem ter a mesma aridade na linha 2 (na expansão de def-overload)"
```

### Genéricos com limites (`forall`)

Exemplo ([`samples/generics.exl`](../samples/generics.exl)):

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

Erros reais ([`audit_generic_bound.exl`](../samples/errors/audit_generic_bound.exl), [`audit_rigid_variable.exl`](../samples/errors/audit_rigid_variable.exl)):

```text
Compiler Error: ".../samples/errors/audit_generic_bound.exl: argumento de bad tem tipo (List Str), esperado (List Int) para o parâmetro x na linha 5"
Compiler Error: ".../samples/errors/audit_rigid_variable.exl: valor do tipo A não pode ser chamado na linha 3"
```

---

## 5. Estreitamento, `as`, padrões e `switch`

Exemplo ([`samples/narrowing.exl`](../samples/narrowing.exl)):

```lisp
(import Extra)
(spec describe (-> [(U Int Str)] (U Int Str)))
(def describe (fn [x] (if (is? x Int) (+ x 1) x)))

(def increment (fn [x] (assert (is? x Int) "esperava Int") (+ x 1)))

(def value (if :true 2 "texto"))
[(describe 4)
 (increment 6)
 (switch value (case [Int n] (+ n 1)) (case [Str s] s))]
;; => {5, 7, 3}
```

Ascrição (`as`) e padrões aninhados em `let`:

```lisp
(let [[n {:label text}] [42 {:label "ok"}]]
  [(as n Num) text])
;; => {42, "ok"}
```

Erros reais ([`is_untestable_type.exl`](../samples/errors/is_untestable_type.exl), [`incomplete_switch.exl`](../samples/errors/incomplete_switch.exl)):

```text
Compiler Error: ".../samples/errors/is_untestable_type.exl: tipo não testável: Unknown na linha 2 (na expansão de is?)"
Compiler Error: ".../samples/errors/incomplete_switch.exl: as exige Int, recebeu (U Int Str); tipos restantes: Str na linha 3 (na expansão de switch)"
```

---

## 6. FFI: `_ffi` e `_unsafe_ffi`

`_ffi` checa argumentos, retorno e callbacks na fronteira; `_unsafe_ffi` confia na `spec`.

Exemplo ([`samples/safe_ffi.exl`](../samples/safe_ffi.exl) e [`samples/ffi_in_macro.exl`](../samples/ffi_in_macro.exl)):

```lisp
(import List)
(spec size (-> [Str] Int))
(def size (_ffi :erlang :byte_size 1))

(spec map-values (-> [(-> [Int] Int) (List Int)] (List Int)))
(def map-values (_ffi :lists :map 2))

[(size "exil") (map-values (fn [n] (+ n 1)) (list 1 2 3))]
;; => {4, [2, 3, 4]}
```

Erros reais ([`ffi_unknown_without_narrowing.exl`](../samples/errors/ffi_unknown_without_narrowing.exl), [`ffi_unknown_in_macro.exl`](../samples/errors/ffi_unknown_in_macro.exl), [`ffi_boundary.exl`](../samples/errors/ffi_boundary.exl)):

```text
Compiler Error: ".../samples/errors/ffi_unknown_without_narrowing.exl: argumento de + tem tipo Unknown, esperado (U Int Float) na linha 2"
Compiler Error: "argumento de + tem tipo Unknown, esperado (U Int Float) na linha 2 (no corpo de bytes)"
Compiler Error: "erro de fronteira em size: esperado Str, recebido 3"
```

---

## 7. Macros, macros de tipo e inspeção

Macros também montam sintaxe de tipo em `def-type` e `spec` ([`samples/type_macros.exl`](../samples/type_macros.exl)).

O CLI e o REPL permitem inspecionar a expansão **sem executar** o programa:

- `--expand-1`: expande um nível.
- `--expand`: expande completamente.
- `--expand --typed`: executa também o `TypeChecker` e omite `spec`.
- No REPL (`./exil --repl`): `:expand-1 <expr>` e `:expand <expr>`.

Saídas reais ([`samples/macro_inspection.exl`](../samples/macro_inspection.exl)):

```text
$ ./exil --expand-1 -e '(import Extra) (def-macro checked [x] (quote (assert (is? (unquote x) Int) "esperava Int"))) (checked 8)'
(assert (is? 8 Int) "esperava Int")

$ ./exil --expand -e '(import Extra) (def-macro checked [x] (quote (assert (is? (unquote x) Int) "esperava Int"))) (checked 8)'
(if (Prelude/matches-type? 8 (type-of Int))
  :true
  (Prelude/panic "esperava Int"))

$ ./exil --expand --typed -e '(spec input Unknown) (def input 8) (if (is? input Int) (/ input 2) 0)'
(def input 8)
(if (Prelude/matches-type? input (type-of Int)) (/ input 2) 0)
```

---

## 8. Tipos recursivos

`def-type` é recursivo por padrão; `switch` desestrutura cada ramo após o estreitamento ([`samples/recursive_types.exl`](../samples/recursive_types.exl)):

```lisp
(def-type IntList (U :nil {:head Int :tail IntList}))

(spec sum-list (-> [IntList] Int))
(def sum-list
  (fn [xs]
    (switch xs
      (case [:nil _] 0)
      (case [{:head Int :tail IntList} {:head h :tail t}]
        (+ h (sum-list t))))))

(sum-list {:head 1 :tail {:head 2 :tail {:head 3 :tail :nil}}})
;; => 6
```
