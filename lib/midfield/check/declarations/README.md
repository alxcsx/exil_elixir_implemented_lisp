# Declarações e definições

```mermaid
flowchart TD
  A["spec, def-type e def"] --> B["Reúne assinaturas adiantadas e prepara declarações"]
  B --> C["Verifica valor contra a assinatura aplicável"]
  C --> D["Valor verificado e anotações da declaração"]
```

| Arquivo | Função |
| --- | --- |
| [`forward_signatures.ex`](forward_signatures.ex) | Coleta assinaturas para referências antecipadas e prepara declarações durante a expansão. |
| [`definition.ex`](definition.ex) | Verifica expressões, funções, sobrecargas e definições FFI contra suas assinaturas. |

O corpo de `usar` é verificado com a assinatura adiantada de `inc`. A chamada final retorna `42`.

```exil
(spec usar (-> [Int] Int))
(def usar (fn [n] (inc n)))
(spec inc (-> [Int] Int))
(def inc (fn [n] (+ n 1)))
(usar 41)
```
