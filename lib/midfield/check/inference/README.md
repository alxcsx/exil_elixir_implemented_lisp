# Inferência

```mermaid
flowchart TD
  A["Nó e ambiente"] --> B["Checa a forma ou chamada"]
  B --> C["Consulta vínculos e relaciona tipos"]
  C --> D["Nó anotado e ambiente resultante"]
```

| Arquivo | Função |
| --- | --- |
| [`forms/`](forms/README.md) | Checa formas especiais, valores literais e identificadores. |
| [`bindings/`](bindings/README.md) | Resolve e constrói os vínculos usados para determinar tipos. |
| [`calls/`](calls/README.md) | Verifica aridade e argumentos, resolve chamadas e aplica estreitamentos. |

O vínculo de `n` tem tipo `Int`, usado na chamada de `+`.

```exil
(let [n 41] (+ n 1))
```
