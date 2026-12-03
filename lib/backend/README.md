# Backend BEAM

O backend transforma módulos tipados em código executável e fornece o suporte a chamadas na BEAM.

```mermaid
sequenceDiagram
  participant Exil as Função Exil
  participant Runtime as Backend.Runtime
  participant Host as Elixir ou Erlang
  Exil->>Runtime: chamar função declarada com _ffi
  Runtime->>Runtime: verificar argumentos e adaptar callbacks
  Runtime->>Host: aplicar função nativa
  Host-->>Runtime: resultado
  Runtime-->>Exil: verificar e adaptar retorno
```

## Perguntas frequentes

**O que entra e o que sai?**

`Emitter.forms/3` recebe a AST tipada e produz formas Erlang. O compilador usa `:compile.forms` para gerar bytecode.

**O que um artefato exporta?**

`init/1` recebe um `Core.RuntimeEnv` com as dependências inicializadas. O código gerado usa `Backend.Runtime`.

**Quando o código carregado pode ser reutilizado?**

O compilador reutiliza slots para programas sem fechamentos e mantém versões persistentes quando há fechamentos.

**Quando uma interseção de funções precisa de despacho?**

Quando as assinaturas geram corpos Erlang diferentes, como no retorno de fechamentos com assinaturas diferentes. Corpos idênticos compartilham uma função.

**Como o backend emite padrões de `let`?**

A expressão é avaliada uma vez e o resultado é ligado às variáveis pelo casamento nativo de tuplas e mapas da BEAM.

## Arquivos

| Arquivo | Módulo | Função |
| --- | --- | --- |
| [`compiler.ex`](compiler.ex) | `Backend.Compiler` | Compila formas Erlang e prepara sua execução ou exportação. |
| [`emitter.ex`](emitter.ex) | `Backend.Emitter` | Baixa nós da AST para o formato abstrato Erlang. |
| [`runtime.ex`](runtime.ex) | `Backend.Runtime` | Fornece chamadas, vínculos de execução e adaptação da FFI. |
| [`beam/`](beam/README.md) | — | Carrega o binário compilado; veja o detalhe da interface. |

## Exemplo

```exil
(spec size (-> [Str] Int))
(def size (_ffi :erlang :byte_size 1))
(size "Exil")
```
