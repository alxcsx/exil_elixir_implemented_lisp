# Anotações de tipo

Os leitores resolvem a sintaxe de tipos e assinaturas no ambiente da compilação.

```mermaid
flowchart LR
  Node["AST de anotação"] --> Kind{"Forma"}
  Kind -->|"spec"| Signature["SignatureParser"]
  Kind -->|"def-type"| Alias["TypeAlias"]
  Kind -->|"Expressão de tipo"| Type["TypeParser"]
  Signature --> Type
  Alias --> Type
  Type --> Canonical["Tipo canônico"]
```

## Perguntas frequentes

**Onde são lidos os limites de `forall`?**

`SignatureParser` registra os parâmetros e limites no escopo da anotação.

**O que torna um alias recursivo válido?**

A autorreferência precisa ser contrativa. Em um alias genérico, ela deve usar os mesmos parâmetros.

**Como obtenho a definição anterior?**

`Type/prev` resolve o vínculo embutido no ambiente e consulta a versão anterior do tipo ou da assinatura.

## Arquivos

| Arquivo | Módulo | Função |
| --- | --- | --- |
| [`signature_parser.ex`](signature_parser.ex) | `Midfield.Check.Annotations.SignatureParser` | Lê `spec`, quantificadores, limites e contratos de predicado. |
| [`type_alias.ex`](type_alias.ex) | `Midfield.Check.Annotations.TypeAlias` | Valida aliases e aplica argumentos aos seus parâmetros. |
| [`type_parser.ex`](type_parser.ex) | `Midfield.Check.Annotations.TypeParser` | Resolve expressões de tipo em descritores internos. |

## Exemplo

```exil
(def-type NumberOrText (U Int Str))
(<: Int NumberOrText)
```
