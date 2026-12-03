# Chamadas e estreitamento

A checagem de aplicações verifica quais argumentos o tipo da função aceita e anota o resultado.

```mermaid
flowchart TD
  Head["Tipo da cabeça"] --> Kind{"Qual tipo?"}
  Kind -->|"Função"| Single["Confere a assinatura"]
  Kind -->|"União"| Union["Confere todos os membros"]
  Kind -->|"Interseção de funções"| Overload["Seleciona assinatura ou verifica cobertura"]
  Kind -->|"Variável de inferência"| Constraint["Acrescenta uma restrição de função"]
```

## Perguntas frequentes

**Por que a união exige mais do que uma sobrecarga?**

Em uma união, qualquer membro pode ser a função em execução, então todos devem aceitar os argumentos. Na interseção, o verificador tenta as assinaturas em ordem até encontrar uma que os aceite.

**Como um predicado estreita o tipo?**

Uma assinatura com `Narrows` marca o identificador e o padrão testável. Os ramos do `if` recebem vínculos próprios.

**Quando o estreitamento vale depois do `if`?**

Quando um dos ramos tem tipo `Never`, o fluxo que segue usa o vínculo do ramo que pode retornar.

## Arquivos

| Arquivo | Módulo | Função |
| --- | --- | --- |
| [`arguments.ex`](arguments.ex) | `Midfield.Check.Inference.Calls.Arguments` | Confere a aridade e impõe restrições sobre os argumentos. |
| [`call.ex`](call.ex) | `Midfield.Check.Inference.Calls.Call` | Despacha a aplicação conforme o vínculo da cabeça. |
| [`narrowing.ex`](narrowing.ex) | `Midfield.Check.Inference.Calls.Narrowing` | Interpreta predicados de tipo e atualiza vínculos por ramo. |
| [`overload.ex`](overload.ex) | `Midfield.Check.Inference.Calls.Overload` | Seleciona assinaturas compatíveis e verifica cobertura de uniões. |
| [`union.ex`](union.ex) | `Midfield.Check.Inference.Calls.Union` | Checa a aplicação de uma união de tipos de função. |

## Exemplo

```exil
(spec x Unknown)
(def x 41)
(if (is? x Int) (+ x 1) 0)
```
