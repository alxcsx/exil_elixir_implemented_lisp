# Chamadas

```mermaid
flowchart TD
  A["Cabeça e argumentos"] --> B["Resolve vínculo e verifica aridade"]
  B --> C["Verifica argumentos e resolve assinatura, sobrecarga ou união"]
  C --> D["Anota resultado e eventual predicado de tipo"]
```

| Arquivo | Função |
| --- | --- |
| [`call.ex`](call.ex) | Despacha chamadas de acordo com o tipo da cabeça. |
| [`arguments.ex`](arguments.ex) | Checa argumentos, aplica restrições e insere estreitamentos graduais. |
| [`narrowing.ex`](narrowing.ex) | Valida descritores de predicados e estreita vínculos nos ramos e na continuação. |
| [`overload.ex`](overload.ex) | Seleciona variantes de uma sobrecarga e verifica cobertura. |
| [`union.ex`](union.ex) | Verifica alternativas de uma união de funções e combina resultados. |

O predicado permite usar `x` como `Int` no primeiro ramo.

```exil
(spec x (U Int Str))
(def x 41)
(if (is? x Int) (+ x 1) 0)
```
