# Verificação de tipos

O verificador devolve a AST anotada e o ambiente resultante da checagem.

```mermaid
sequenceDiagram
  participant Checker as TypeChecker
  participant Env as Core.Env
  participant Infer as Core.Infer
  Checker->>Env: preparar assinaturas antecipadas
  Checker->>Env: consultar vínculos e assinaturas
  Env-->>Checker: tipos e escopo
  Checker->>Infer: impor restrições de subtipagem
  Infer-->>Checker: sucesso ou conflito de tipos
  Checker->>Env: registrar definições verificadas
```

## Perguntas frequentes

**Por que uma função pode citar outra ainda não definida?**

Uma `spec` permite conferir a referência adiantada. A checagem de inicialização exige que as dependências já existam quando forem usadas.

**Onde fica o tipo de retorno da chamada?**

Em `:result_type` no nó da AST. Um identificador pode guardar o vínculo resolvido em `:checked_binding`.

**Quem prepara a assinatura exibida em execução?**

`RuntimeSignature` acrescenta `:display_type` com os limites que a inferência conhece.

## Arquivos

| Arquivo | Módulo | Função |
| --- | --- | --- |
| [`definition_readiness.ex`](definition_readiness.ex) | `Midfield.Check.DefinitionReadiness` | Impede a inicialização com dependências ainda indefinidas. |
| [`runtime_signature.ex`](runtime_signature.ex) | `Midfield.Check.RuntimeSignature` | Registra o tipo de exibição nas assinaturas da AST. |
| [`type_checker.ex`](type_checker.ex) | `Midfield.Check.TypeChecker` | Despacha as formas e reúne o resultado da checagem. |
| [`declarations/`](declarations/README.md) | — | Prepara declarações e confere valores contra as assinaturas. |
| [`annotations/`](annotations/README.md) | — | Transforma a sintaxe dos tipos em descritores canônicos. |
| [`inference/`](inference/README.md) | — | Checa formas e chamadas e resolve vínculos. |
