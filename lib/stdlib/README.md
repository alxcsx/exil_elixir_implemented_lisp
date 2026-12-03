# Biblioteca padrão

A biblioteca padrão fornece operadores, macros do Prelude, ferramentas para montar AST e macros opcionais de `Extra`.

```mermaid
graph LR
  Pipeline["Pipeline"] -->|"Inicializa"| Prelude["Prelude"]
  Program["Programa Exil"] -->|"Acesso implícito"| Prelude
  Macro["Macro Exil"] -->|"Pode importar"| Ast["Ast"]
  Ast -->|"FFI para nós"| CoreAST["Core.AST"]
```

## Perguntas frequentes

**Quando o Prelude está disponível?**

`Pipeline.base_env/0` inicializa o módulo com operadores, tipos comuns e macros como `is?` e `switch`.

**Como construo AST em uma macro?**

Importe `Ast` para usar seus construtores e acessores ou use `quote` com `unquote`.

**Onde é definido o estreitamento de tipo?**

`Prelude/matches-type?` declara `Narrows`. O verificador usa essa assinatura para interpretar o predicado.

**Como uma macro cria um nome temporário?**

`(gensym)` devolve um identificador único, que a macro pode inserir onde precisa vincular ou consultar o valor.

**Como uso `def-overload`?**

`(import Extra)` disponibiliza `def-overload` e `Extra/def-overload`. Cada cláusula declara sua assinatura, seus parâmetros e seu corpo. [Exemplo de sobrecarga](../../samples/overload.exl)

## Arquivos

| Arquivo | Módulo | Função |
| --- | --- | --- |
| [`prelude.exl`](prelude.exl) | `Prelude` | Define operações e macros apoiadas no núcleo e na FFI. |
| [`ast.exl`](ast.exl) | `Ast` | Usa `Core.AST` para construir e consultar nós. Os predicados são escritos em Exil. |
| [`extra.exl`](extra.exl) | `Extra` | Define `def-overload`, `assert`, `not` e `**`. |
| [`list.exl`](list.exl) | `List` | Define `list`, `length`, `head`, `tail` e `append`. |
| [`reflection.exl`](reflection.exl) | `Reflection` | Define `get-type`, `type-info` e `instance-of?` para reflexão de tipos. |
| [`switch.exl`](switch.exl) | `Switch` | Implementa a expansão de `switch` usando `List` e `Ast`, sem poluir o `Prelude`. |

## Exemplo

```exil
(if (is? 42 Int) :true :false)
```
