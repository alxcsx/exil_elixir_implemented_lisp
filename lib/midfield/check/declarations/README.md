# Declarações e assinaturas

Esta etapa prepara assinaturas adiantadas e confere a implementação das definições.

```mermaid
stateDiagram-v2
  state "Assinatura disponível" as Forward
  state "Definição verificada" as Checked
  state "Uso imediato liberado" as Ready
  [*] --> Forward : coleta spec antes do def
  Forward --> Checked : verifica o valor do def
  Checked --> Ready : dependências já definidas
  Ready --> [*]
```

## Perguntas frequentes

**O que entra na tabela adiantada?**

A primeira assinatura elegível de uma definição `fn` posterior no mesmo módulo. A referência adiantada é verificada em corpos autorizados.

**Quem verifica os corpos de uma função sobrecarregada?**

`Definition` confere o mesmo corpo com cada assinatura, guardando as variantes verificadas na AST.

**Quem barra o uso cedo demais?**

[DefinitionReadiness](../definition_readiness.ex) percorre as referências e as dependências antes de permitir o uso imediato.

## Arquivos

| Arquivo | Módulo | Função |
| --- | --- | --- |
| [`definition.ex`](definition.ex) | `Midfield.Check.Declarations.Definition` | Confere o valor de um `def` contra sua assinatura. |
| [`forward_signatures.ex`](forward_signatures.ex) | `Midfield.Check.Declarations.ForwardSignatures` | Coleta assinaturas antecipadas e prepara declarações para expansão. |

## Exemplo

```exil
(spec run (-> [Int] Int))
(def run (fn [n] (inc n)))
(spec inc (-> [Int] Int))
(def inc (fn [n] (+ n 1)))
(run 41)
```
