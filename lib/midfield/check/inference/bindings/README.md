# Vínculos

Um vínculo reúne o tipo de uma expressão com as informações necessárias para chamá-la ou reutilizá-la.

```mermaid
classDiagram
  class Binding {
    type
    arity
  }
  class Signature {
    args
    result
    type_vars
    bounds
  }
  class Scheme {
    type
    nodes
    level
  }
  Binding --> "0..1" Signature : assinatura
  Binding --> "0..1" Scheme : esquema
```

## Perguntas frequentes

**O que a aridade representa?**

É um inteiro, um mínimo para função variádica ou `:unknown`.

**Quando se instancia um vínculo?**

O uso de uma definição generalizada ou de uma assinatura com parâmetros de tipo recebe variáveis de inferência próprias.

**Que campos aparecem em definições de módulo?**

`:definition_key` identifica o par módulo e nome. `:definition_dependencies` registra as dependências para checar usos adiantados.

**Para que serve `:ffi_unwrap`?**

Indica quando o tipo de um literal de AST deve ser tratado como o tipo do valor ao verificar uma chamada FFI.

**Como um padrão de `let` obtém o tipo do campo?**

A checagem exige que a forma seja garantida antes de projetar cada campo ou posição. Em uniões, combina os tipos possíveis de cada vínculo.

## Arquivos

| Arquivo | Módulo | Função |
| --- | --- | --- |
| [`binding.ex`](binding.ex) | `Midfield.Check.Inference.Bindings.Binding` | Resolve tipos e aridades de nós e instancia vínculos. |
| [`ffi.ex`](ffi.ex) | `Midfield.Check.Inference.Bindings.Ffi` | Extrai o alvo FFI e anota o tratamento de argumentos. |
| [`let_pattern.ex`](let_pattern.ex) | `Midfield.Check.Inference.Bindings.LetPattern` | Verifica padrões irrefutáveis e projeta seus tipos. |
| [`inference.ex`](inference.ex) | `Midfield.Check.Inference.Bindings.Inference` | Infere vínculos de formas a partir dos seus componentes. |

## Exemplo

```exil
(let [x 42] x)
```
