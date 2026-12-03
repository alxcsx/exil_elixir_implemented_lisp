# Biblioteca padrão

A biblioteca padrão fornece operadores, macros do Prelude e ferramentas para montar AST em Exil.

```mermaid
graph LR
  Pipeline["Pipeline"] -->|"Inicializa"| Prelude["Prelude"]
  Program["Programa Exil"] -->|"Acesso implícito"| Prelude
  Macro["Macro Exil"] -->|"Pode importar"| Ast["Ast"]
  Ast -->|"FFI para nós"| CoreAST["Core.AST"]
```

## Perguntas frequentes

**Quando o Prelude está disponível?**

`Pipeline.base_env/0` inicializa o módulo com operadores, tipos comuns e macros como `is?` e `type-case`.

**Como construo AST em uma macro?**

Importe `Ast` para usar seus construtores e acessores ou use `quote` com `unquote`.

**Onde é definido o estreitamento de tipo?**

`Prelude/matches-type?` declara `Narrows`. O verificador usa essa assinatura para interpretar o predicado.

**Como uma macro cria um nome temporário?**

`(gensym)` devolve um identificador único, que a macro pode inserir onde precisa vincular ou consultar o valor.

## Arquivos

| Arquivo | Módulo | Função |
| --- | --- | --- |
| [`prelude.exl`](prelude.exl) | `Prelude` | Define operações e macros apoiadas no núcleo e na FFI. |
| [`ast.exl`](ast.exl) | `Ast` | Usa `Core.AST` para construir e consultar nós. Os predicados são escritos em Exil. |

## Exemplo

```exil
(if (is? 42 Int) :true :false)
```
