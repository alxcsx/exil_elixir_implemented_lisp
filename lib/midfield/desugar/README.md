# Normalização da AST

A normalização converte a sintaxe variádica de `fn` na forma que o verificador e o backend consomem.

```mermaid
flowchart LR
  Surface["Parâmetros x, barra vertical, rest"] --> Remove["Remove o separador"]
  Remove --> Tuple["Tupla de parâmetros x, rest"]
  Remove --> Meta["meta.variadic = 1"]
```

## Perguntas frequentes

**Quando ocorre a normalização?**

Depois da expansão, antes da checagem. A passagem percorre funções também em formas aninhadas.

**Onde fica a posição do parâmetro rest?**

A chave `:variadic` na tupla guarda o número de parâmetros fixos.

**O que acontece se a barra estiver mal posicionada?**

A passagem devolve um erro com a linha em que encontrou a lista de parâmetros inválida.

## Arquivos

| Arquivo | Módulo | Função |
| --- | --- | --- |
| [`desugar.ex`](desugar.ex) | `Midfield.Desugar.Desugar` | Normaliza o parâmetro rest e sua anotação na AST. |

## Exemplo

```exil
(fn [x | rest] x)
```
