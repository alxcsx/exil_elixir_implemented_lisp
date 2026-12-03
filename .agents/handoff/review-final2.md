# Revisão de a280a43..0fd28ff

Quatro bloqueadores reproduzidos compilando `lib/*.ex` e seus subdiretórios com `elixirc` e executando `Pipeline.run/1`. Cada bloco abaixo é um programa Exil independente.

## 1. A autorreferência de alias qualificado perde o módulo

`lib/core/type.ex:255` reconstrói a autorreferência como `R`. `lib/stdlib/switch.exl:67` tenta resolver esse nome no chamador e falha com “tipo não declarado: R”. O mesmo tipo é válido com `else`, que evita essa reconstrução. Em execução, `(type-info (type-of A/R))` também gera `(U :nil [Int R])`, cuja autorreferência está fora do escopo.

```lisp
(def-module M (def-type R (U :nil [Int R])))
(import M as A)
(spec f (-> [A/R] Int))
(def f (fn [x] (switch x (case [A/R _] 1))))
(f :nil)
```

## 2. O teste de aridade deixa de valer abaixo do primeiro nível recursivo

`lib/stdlib/switch.exl:80` reaproveita a autorreferência original, que restaura a assinatura `(-> [Int] Int)` no segundo nível. O `as` da linha 197 rejeita o sujeito, embora ambas as funções tenham aridade 1. Acrescentar `(else 0)` produz `1`.

```lisp
(def-type R (U :nil [(-> [Int] Int) R]))
(spec f (-> [[(-> [Unknown] Unknown) [(-> [Unknown] Unknown) :nil]]] Int))
(def f (fn [x] (switch x (case [R _] 1))))
(f [(fn [x] x) [(fn [x] x) :nil]])
```

## 3. Uma macro de anotação funciona com else, mas falha no switch exaustivo

`lib/stdlib/switch.exl:67` chama `type-info` sobre a sintaxe ainda sem expansão. `lib/midfield/check/annotations/type_info.ex:20` trata `number-type` como alias e retorna “tipo não declarado: number-type”. Acrescentar `(else 0)` produz `1`.

```lisp
(def-macro number-type [] (quote Int))
(switch 1 (case [(number-type) n] n))
```

## 4. type-info falha sobre get-type de uma função inferida

`lib/core/type.ex:194` devolve a assinatura da função com variáveis internas de inferência. A conversão de `lib/core/type.ex:279` falha com “valor não é um tipo: {:infer, …}”. Esperado: a AST da assinatura, com tipos representáveis na sintaxe Exil.

```lisp
(import Reflection)
(type-info (get-type (fn [x] x)))
```
