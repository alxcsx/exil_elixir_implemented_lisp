# Inferência de expressões

A checagem combina a estrutura do nó com os vínculos e restrições disponíveis.

```mermaid
flowchart LR
  Node["Nó da AST"] --> Form{"Forma especial ou dado?"}
  Form -->|"Sim"| Forms["Checagem da forma"]
  Form -->|"Chamada"| Calls["Checagem da aplicação"]
  Forms --> Bindings["Consulta e construção de vínculos"]
  Calls --> Bindings
  Calls --> Solver["Restrições no solver"]
```

## Perguntas frequentes

**Quem decide como ler um nó?**

`TypeChecker` despacha as formas especiais. Para uma aplicação, a checagem depende do tipo da cabeça.

**Como descubro o tipo de uma expressão já checada?**

`Binding.binding_for/2` usa as anotações da AST, como `:result_type`, ou resolve o vínculo no ambiente.

**Como um parâmetro sem anotação recebe tipo?**

A checagem de `fn` cria variáveis de inferência. Os usos do parâmetro acrescentam restrições durante a travessia.

## Arquivos

| Arquivo | Módulo | Função |
| --- | --- | --- |
| [`forms/`](forms/README.md) | — | Checa formas especiais, dados e identificadores. |
| [`bindings/`](bindings/README.md) | — | Monta, consulta e instancia os vínculos de tipos. |
| [`calls/`](calls/README.md) | — | Verifica chamadas e propaga estreitamentos. |
