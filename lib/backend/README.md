# Backend BEAM

Converte a AST tipada para Erlang Abstract Format, compila com `:compile.forms/2`, carrega na VM e fornece o suporte de execução e fronteira FFI.

```mermaid
sequenceDiagram
  participant Exil as Código Exil
  participant Runtime as Backend.Runtime
  participant Host as Erlang / Elixir
  Exil->>Runtime: chamar função _ffi
  Runtime->>Runtime: adaptar callbacks (aridade 0..254)
  Runtime->>Host: aplicar módulo:função/aridade
  Host-->>Runtime: valor retornado
  Runtime->>Runtime: checar retorno e estruturas contra spec
  Runtime-->>Exil: valor validado ou erro de fronteira
```

## Perguntas frequentes

**O que um módulo `.beam` exportado expõe?**

Exporta `init/1`, que recebe um `Core.RuntimeEnv` com o `Prelude` e dependências carregadas, apoiando-se em `Backend.Runtime`.

**Como os módulos carregados são gerenciados na VM?**

`Backend.Beam.Loader` chama `:code.load_binary/3` em memória (`nofile`). O compilador reutiliza slots sem fechamentos e limita versões persistentes a 4096.

**Quando uma sobrecarga usa despacho em execução?**

Se todas as variantes emitem o mesmo corpo Erlang, o `Emitter` gera uma única função. Só quando diferem ele emite `Backend.Runtime.dispatch_overload/2`.

**Como padrões de `let` são emitidos?**

A expressão é avaliada uma vez e desestruturada com casamento nativo de tuplas e mapas da BEAM.

## Arquivos

| Arquivo | Módulo | Função |
| --- | --- | --- |
| [`compiler.ex`](compiler.ex) | `Backend.Compiler` | Compila Abstract Forms com `:compile.forms/2`, executa ou grava `.beam`. |
| [`emitter.ex`](emitter.ex) | `Backend.Emitter` | Baixa nós da AST tipada para Erlang Abstract Format preservando linhas. |
| [`runtime.ex`](runtime.ex) | `Backend.Runtime` | Suporte em execução: chamadas, vínculos, sobrecarga e fronteira FFI. |
| [`beam/loader.ex`](beam/loader.ex) | `Backend.Beam.Loader` | Carrega binários BEAM em memória via `:code.load_binary/3`. |
