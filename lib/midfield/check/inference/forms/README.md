# Formas da linguagem

Cada forma valida sua estrutura, checa subexpressões e registra suas anotações na AST.

```mermaid
flowchart LR
  Form["Forma reconhecida"] --> Children["Checa subexpressões no escopo"]
  Children --> Meta["Registra tipo, vínculo ou assinatura"]
  Meta --> Output["Nó e ambiente resultante"]
```

## Perguntas frequentes

**Onde são introduzidos os nomes locais?**

`Fn` e `Let` checam seus corpos em ambientes derivados, depois de vincular parâmetros ou nomes locais. `Let` também aceita padrões de mapa e tupla.

**Quem combina os resultados de `if`?**

`If` checa cada ramo no ambiente correspondente e registra o tipo resultante.

**Como chega um contrato FFI à execução?**

A forma FFI valida módulo, função e aridade. A checagem de declaração acrescenta a assinatura, quando há `spec`.

**O que faz `Type/prev`?**

Seleciona o vínculo anterior no contexto de uma redefinição. Essa referência é marcada para o backend.

**O que `as` muda na AST?**

A checagem registra o tipo pedido no resultado. O backend emite a expressão original.

## Arquivos

| Arquivo | Módulo | Função |
| --- | --- | --- |
| [`def.ex`](def.ex) | `Midfield.Check.Inference.Forms.Def` | Verifica o corpo de uma definição e registra o vínculo de módulo. |
| [`def_type.ex`](def_type.ex) | `Midfield.Check.Inference.Forms.DefType` | Registra aliases, incluindo sua referência recursiva temporária. |
| [`ffi.ex`](ffi.ex) | `Midfield.Check.Inference.Forms.Ffi` | Valida a forma externa antes da checagem de chamadas. |
| [`fn.ex`](fn.ex) | `Midfield.Check.Inference.Forms.Fn` | Infere a assinatura de uma função a partir dos usos dos parâmetros. |
| [`if.ex`](if.ex) | `Midfield.Check.Inference.Forms.If` | Checa os ramos e combina os tipos de resultado. |
| [`let.ex`](let.ex) | `Midfield.Check.Inference.Forms.Let` | Checa valores e introduz nomes em um escopo local. |
| [`literal.ex`](literal.ex) | `Midfield.Check.Inference.Forms.Literal` | Percorre dados e resolve identificadores como expressões. |
| [`type_forms.ex`](type_forms.ex) | `Midfield.Check.Inference.Forms.TypeForms` | Checa descritores, subtipagem e acesso a uma definição anterior. |

## Exemplo

```exil
(let [n 41] (if (== n 41) (+ n 1) 0))
```
