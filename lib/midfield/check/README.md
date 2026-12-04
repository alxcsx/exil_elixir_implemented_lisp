# Verificação de tipos (`midfield/check/`)

## Entrada e saída

[`TypeChecker`](type_checker.ex) recebe a AST expandida e normalizada e um `Core.Env`. Retorna a AST reescrita e anotada para o motor, junto do ambiente atualizado, ou um diagnóstico. [`RuntimeSignature`](runtime_signature.ex) preserva assinaturas e tipos para uso em execução.

## Anotações (`spec`, `def-type`)

Uma [`spec`](annotations/signature_parser.ex) declara o tipo da próxima definição correspondente e não aparece na AST executável. Pode declarar genéricos com `forall` e sobrecargas com `&`; para uma `fn` sobrecarregada, o verificador checa o corpo por assinatura. [`def-type`](annotations/type_alias.ex) registra aliases, inclusive parametrizados ou recursivos quando a autorreferência está sob um construtor de tipo.

## Inferência de literais, `let`, `if` e `fn`

- [`Literal`](inference/forms/literal.ex) obtém o tipo dos literais e dos elementos de coleções e resolve identificadores.
- [`let`](inference/forms/let.ex) verifica vínculos na ordem em que aparecem. Atribui tipos aos nomes de padrões de tupla ou mapa a partir do valor associado.
- [`if`](inference/forms/if.ex) combina os tipos dos ramos alcançáveis. Ramos inalcançáveis ainda são verificados, mas não contribuem para o resultado.
- [`fn`](inference/forms/fn.ex) sem assinatura declarada introduz variáveis de inferência para os parâmetros. O corpo restringe essas variáveis e fornece o tipo de retorno.

## Chamadas (argumentos, uniões e sobrecargas)

[`Call`](inference/calls/call.ex) distingue uma assinatura simples, uma [união](inference/calls/union.ex) de funções e uma [sobrecarga](inference/calls/overload.ex). Uma variável inferida na posição de função recebe uma restrição de tipo de função.

```mermaid
flowchart TD
  Call["Chamada"] --> Type{"Tipo do valor chamado"}
  Type -->|"Função"| Single["Checar aridade e argumentos"]
  Type -->|"União"| All["Checar a chamada contra todos os membros"]
  Type -->|"Sobrecarga"| First{"Uma assinatura aceita todos os argumentos?"}
  First -->|"Sim"| Chosen["Usar o retorno da primeira compatível"]
  First -->|"Não"| Cover["Checar cobertura das alternativas de união dos argumentos"]
  Type -->|"Variável inferida"| Infer["Impor restrição de função"]
  Single --> Accept{"Checagem satisfeita?"}
  All --> Accept
  Cover --> Accept
  Infer --> Accept
  Accept -->|"Sim"| Result["Anotar o tipo de retorno calculado"]
  Accept -->|"Não"| Error["Emitir diagnóstico"]
  Chosen --> Result
```

Uma chamada sobre união de funções que passa na checagem retorna a união dos retornos. Para sobrecargas, se nenhuma assinatura aceita os argumentos sem decompor seus tipos, cada combinação das alternativas de união deve ser aceita por alguma assinatura. O resultado é a união dos retornos escolhidos. `Unknown` não é chamável.

## Estreitamento nos ramos

Com um predicado `Narrows`, como o usado por `is?`, [`Narrowing`](inference/calls/narrowing.ex) refina o tipo de um identificador testado no ramo verdadeiro e subtrai o padrão no falso. Se um dos caminhos for inalcançável ou produzir `Never`, o estreitamento do outro continua valendo após o `if` na mesma sequência.

## Recursão e referências antecipadas

Uma função sem `spec` pode chamar a si mesma; o tipo do corpo deve satisfazer as restrições dessas chamadas. Para recursão mútua no mesmo módulo, [`ForwardSignatures`](declarations/forward_signatures.ex) registra `spec`s antecipadamente para uso nos corpos. [`DefinitionReadiness`](definition_readiness.ex) impede chamadas no topo antes que todas as dependências tenham sido definidas.

## Fronteiras FFI

[`Ffi`](inference/bindings/ffi.ex) exige módulo e função como símbolos literais e valida a aridade declarada. Sem `spec`, os parâmetros e o resultado são `Unknown`. Com `spec`, o verificador confere a aridade e anota o contrato para `_ffi`; `_unsafe_ffi` usa a assinatura sem exigir os testes de tipo na fronteira em execução.

## Diagnósticos

[`Diagnostic`](../diagnostics/diagnostic.ex) usa os metadados para indicar linha e, quando presente, a macro que gerou a forma. O verificador prefixa o caminho do arquivo quando o ambiente o conhece.
