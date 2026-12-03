# Verificação de tipos (`midfield/check/`)

Resolve anotações, infere restrições, estreita tipos por fluxo e entrega a AST anotada para o backend.

```mermaid
sequenceDiagram
  participant Checker as TypeChecker
  participant Env as Core.Env
  participant Infer as Core.Infer
  Checker->>Env: registrar assinaturas antecipadas (spec)
  Checker->>Env: consultar vínculos, aliases e escopo
  Env-->>Checker: tipos e metadados
  Checker->>Infer: impor restrições de subtipagem
  Infer-->>Checker: ok ou conflito de tipos
  Checker->>Env: gravar definições e assinaturas checadas
```

## Perguntas frequentes

**Como funcionam referências antecipadas em recursão mútua?**

`ForwardSignatures` pré-registra `spec`s do módulo. `DefinitionReadiness` bloqueia chamadas no topo enquanto alguma dependência ainda não foi definida.

**Como sobrecargas (`&`) são checadas?**

`Declarations.Definition` verifica o corpo de `fn` uma vez por assinatura e grava as variantes em `meta.overload_variants`. Ramos inalcançáveis (`Never`) não poluem o retorno do `if`.

**Por que chamadas a uniões diferem de chamadas a interseções?**

Em uma união de funções, todos os membros devem aceitar os argumentos. Em uma interseção (sobrecarga), basta o primeiro membro compatível (ou cobertura por alternativas de união).

**Como o estreitamento (`is?` / `Narrows`) propaga pelos ramos?**

`Calls.Narrowing` refina o tipo no ramo verdadeiro, subtrai no ramo falso e propaga o ramo restante na continuação quando o outro tem tipo `Never`.

**Onde fica o tipo inferido de cada expressão?**

Nos metadados da AST (`:result_type`, `:checked_binding`, `:inferred_signature` e `:display_type` via `RuntimeSignature`).

## Arquivos

| Arquivo | Módulo | Função |
| --- | --- | --- |
| [`type_checker.ex`](type_checker.ex) | `Midfield.Check.TypeChecker` | Despacha formas de topo/expressão e agrega o resultado da checagem. |
| [`definition_readiness.ex`](definition_readiness.ex) | `Midfield.Check.DefinitionReadiness` | Rejeita chamadas de topo a definições com dependências pendentes. |
| [`runtime_signature.ex`](runtime_signature.ex) | `Midfield.Check.RuntimeSignature` | Anota `:display_type` nas assinaturas preservadas para execução. |
| [`annotations/type_parser.ex`](annotations/type_parser.ex) | `Midfield.Check.Annotations.TypeParser` | Converte sintaxe de tipo em descritores canônicos. |
| [`annotations/signature_parser.ex`](annotations/signature_parser.ex) | `Midfield.Check.Annotations.SignatureParser` | Interpreta assinaturas `spec`, `forall`, `&` e `Narrows`. |
| [`annotations/type_alias.ex`](annotations/type_alias.ex) | `Midfield.Check.Annotations.TypeAlias` | Valida contratividade e registra aliases recursivos de `def-type`. |
| [`annotations/type_info.ex`](annotations/type_info.ex) | `Midfield.Check.Annotations.TypeInfo` | Implementa `Reflection/type-info` desdobrando aliases um nível. |
| [`declarations/definition.ex`](declarations/definition.ex) | `Midfield.Check.Declarations.Definition` | Checa `def` contra `spec`, sobrecargas e contratos FFI. |
| [`declarations/forward_signatures.ex`](declarations/forward_signatures.ex) | `Midfield.Check.Declarations.ForwardSignatures` | Coleta `spec`s antecipadas do módulo antes da passagem principal. |
| [`inference/bindings/binding.ex`](inference/bindings/binding.ex) | `Midfield.Check.Inference.Bindings.Binding` | Resolve vínculos, instancia esquemas genéricos e calcula tipos de nós. |
| [`inference/bindings/ffi.ex`](inference/bindings/ffi.ex) | `Midfield.Check.Inference.Bindings.Ffi` | Valida alvo/aridade de `_ffi` e `_unsafe_ffi` e anota contratos. |
| [`inference/bindings/inference.ex`](inference/bindings/inference.ex) | `Midfield.Check.Inference.Bindings.Inference` | Generaliza variáveis de inferência em esquemas `forall`. |
| [`inference/bindings/let_pattern.ex`](inference/bindings/let_pattern.ex) | `Midfield.Check.Inference.Bindings.LetPattern` | Valida e projeta padrões de tupla e mapa em `let`. |
| [`inference/calls/call.ex`](inference/calls/call.ex) | `Midfield.Check.Inference.Calls.Call` | Despacha aplicações conforme o tipo do chamado. |
| [`inference/calls/arguments.ex`](inference/calls/arguments.ex) | `Midfield.Check.Inference.Calls.Arguments` | Confere aridade, impõe restrições e formata erros de argumento. |
| [`inference/calls/narrowing.ex`](inference/calls/narrowing.ex) | `Midfield.Check.Inference.Calls.Narrowing` | Aplica `Narrows` nos ramos e continuações de `if`. |
| [`inference/calls/overload.ex`](inference/calls/overload.ex) | `Midfield.Check.Inference.Calls.Overload` | Seleciona assinatura em interseções e verifica cobertura de uniões. |
| [`inference/calls/union.ex`](inference/calls/union.ex) | `Midfield.Check.Inference.Calls.Union` | Checa aplicação sobre uniões de tipos de função. |
| [`inference/forms/def.ex`](inference/forms/def.ex) | `Midfield.Check.Inference.Forms.Def` | Verifica `def`, recursão e sombreamento de vínculos. |
| [`inference/forms/def_type.ex`](inference/forms/def_type.ex) | `Midfield.Check.Inference.Forms.DefType` | Checa e registra `def-type` no ambiente. |
| [`inference/forms/ffi.ex`](inference/forms/ffi.ex) | `Midfield.Check.Inference.Forms.Ffi` | Checa formas `_ffi` e `_unsafe_ffi` em posição de expressão. |
| [`inference/forms/fn.ex`](inference/forms/fn.ex) | `Midfield.Check.Inference.Forms.Fn` | Infere assinaturas de funções anônimas a partir do corpo. |
| [`inference/forms/if.ex`](inference/forms/if.ex) | `Midfield.Check.Inference.Forms.If` | Checa ramos de `if`, estreitamento e ramos inalcançáveis (`Never`). |
| [`inference/forms/let.ex`](inference/forms/let.ex) | `Midfield.Check.Inference.Forms.Let` | Checa vínculos locais e padrões em `let`. |
| [`inference/forms/literal.ex`](inference/forms/literal.ex) | `Midfield.Check.Inference.Forms.Literal` | Checa literais, coleções e referências a identificadores. |
| [`inference/forms/type_forms.ex`](inference/forms/type_forms.ex) | `Midfield.Check.Inference.Forms.TypeForms` | Checa `as`, `type-of`, `<:` e `Type/prev`. |
