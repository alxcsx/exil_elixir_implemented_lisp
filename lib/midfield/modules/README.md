# 1. Plano de módulos

```mermaid
flowchart TD
  A["Formas do parser e caminho de entrada"] --> B["Descobre arquivos e identifica módulos"]
  B --> C["Ordena os módulos do arquivo"]
  C --> D["Resolve imports e carrega dependências"]
  D --> E["Plano de pares módulo e arquivo"]
```

| Arquivo | Função |
| --- | --- |
| [`identify.ex`](identify.ex) | Separa módulos e formas soltas, qualifica nomes aninhados e deriva nomes de arquivos. |
| [`discover.ex`](discover.ex) | Determina a raiz, classifica a entrada e registra módulos encontrados. |
| [`order.ex`](order.ex) | Ordena dependências entre módulos do mesmo conjunto e detecta ciclos. |
| [`plan.ex`](plan.ex) | Resolve imports, carrega arquivos de dependências e agrega o plano. |

O plano ordena `Util` antes de `App` por causa do import.

```exil
(def-module App (import Util) (inc 41))
(def-module Util (def inc (fn [n] (+ n 1))))
```
