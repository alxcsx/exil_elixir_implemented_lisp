# Relações entre tipos

As operações sobre tipos canônicos sustentam a checagem estrutural, os testes de tipo e os diagnósticos.

```mermaid
flowchart BT
  Never["Never"] --> Int["Int"]
  Never --> Float["Float"]
  Int --> Num["Num = união de Int e Float"]
  Float --> Num
  Num --> Unknown["Unknown"]
```

## Perguntas frequentes

**O que indicam as setas?**

Cada seta liga um subtipo a um supertipo. O diagrama mostra apenas um trecho da hierarquia.

**Como tipos recursivos são comparados?**

A comparação desdobra referências recursivas e registra pares já visitados para encerrar a travessia.

**O que um teste de função observa?**

O descritor de teste preserva a aridade. Os parâmetros ficam como `Never` e o retorno como `Unknown`.

## Arquivos

| Arquivo | Módulo | Função |
| --- | --- | --- |
| [`format.ex`](format.ex) | `Core.Type.Format` | Renderiza descritores canônicos na sintaxe Exil. |
| [`narrow.ex`](narrow.ex) | `Core.Type.Narrow` | Gera padrões testáveis e estima a interseção ou subtração de tipos. |
| [`subtype.ex`](subtype.ex) | `Core.Type.Subtype` | Compara tipos estruturais, uniões, interseções e funções. |
| [`type.ex`](../type.ex) | `Core.Type` | Arquivo pai com a representação e a API das operações. |

## Exemplo

```exil
(<: Int Num)
```
