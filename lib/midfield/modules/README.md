# Plano de módulos

O planejamento resolve os módulos da entrada e as dependências antes da expansão de macros.

```mermaid
graph LR
  Entry["Arquivo de entrada"] --> App["App"]
  Entry --> Util["Util"]
  App -->|"import Util"| Util
  Util -->|"Entra primeiro"| Plan["Plano"]
  App -->|"Entra depois"| Plan
```

## Perguntas frequentes

**Como um módulo recebe seu nome?**

`def-module` declara o nome. Formas soltas usam o nome derivado do arquivo, ou `:__main__` quando a entrada não tem caminho.

**Qual a diferença entre `.exl` e `.exls`?**

`.exl` usa a raiz e o registro de módulos. `.exls` é um script e admite imports por caminho relativo.

**Quando um import falha?**

O plano rejeita dependências circulares, nomes desconhecidos e módulos conflitantes no registro.

## Arquivos

| Arquivo | Módulo | Função |
| --- | --- | --- |
| [`discover.ex`](discover.ex) | `Midfield.Modules.Discover` | Encontra a raiz e registra módulos encontrados nos arquivos. |
| [`identify.ex`](identify.ex) | `Midfield.Modules.Identify` | Separa formas soltas e módulos declarados e qualifica seus nomes. |
| [`order.ex`](order.ex) | `Midfield.Modules.Order` | Ordena módulos de uma unidade segundo o grafo de imports. |
| [`plan.ex`](plan.ex) | `Midfield.Modules.Plan` | Monta o plano de compilação por módulo e arquivo. |

## Exemplo

```exil
(def-module App (import Util) (inc 41))
(def-module Util (def inc (fn [n] (+ n 1))))
```
