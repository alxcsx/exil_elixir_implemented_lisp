# Motores de execução

## Execução da AST tipada

O motor recebe a AST após expansão, normalização e verificação de tipos. O interpretador a percorre diretamente; a geração de código Erlang traduz a AST antes de executar. A seleção vale também para corpos de macros e entradas do REPL.

```mermaid
block-beta
  columns 2
  T["AST tipada"]:2
  I["Interpretador"] E["Abstract Format"]
  space B["Bytecode BEAM"]
  R["Runtime e Messages"]:2
  T --> I
  T --> E
  E --> B
  I --> R
  B --> R
```

## `Runtime` e `Messages`

[`Backend.Runtime`](runtime.ex) gerencia vínculos, chamadas, cache de expansão e fronteira FFI. `_ffi` verifica argumentos e retorno de acordo com o contrato e adapta callbacks; `_unsafe_ffi` não faz essas verificações de tipos. [`Backend.Messages`](messages.ex) centraliza mensagens de execução e de geração de código.

## Interpretador (obrigatório)

[`Backend.Interpreter`](interpreter.ex) implementa `Core.Engine` sem emitir bytecode. Avalia as formas em sequência, cria fechamentos com o ambiente léxico e devolve o último valor e o ambiente atualizado.

## Codegen Erlang (opcional)

[`Backend.Compiler`](compiler.ex) é o padrão em [`config/config.exs`](../../config/config.exs). [`Backend.Emitter`](emitter.ex) traduz a AST para Erlang Abstract Format com informação de linha. O compilador chama `:compile.forms/2`; para execução imediata, [`Backend.Beam.Loader`](beam/loader.ex) carrega o binário em memória com `:code.load_binary/3`.

## Sobrecargas e padrões em execução

O interpretador usa `Runtime.dispatch_overload/2` para selecionar a primeira variante compatível. O gerador só emite esse despacho quando os corpos Erlang das variantes diferem; corpos idênticos são compartilhados.

Em `let`, os dois motores avaliam cada expressão vinculada uma vez. O interpretador percorre os padrões de tupla e mapa; o gerador usa casamento de padrões nativo da BEAM.

## Geração e inspeção de `.beam`

Com o gerador configurado, `--compile --target DIR` grava os módulos da entrada e as dependências do plano. Os artefatos exportam `init/1`, que recebe um `Core.RuntimeEnv` com o Prelude e as dependências já inicializados e usa `Backend.Runtime`. `--emit-abstract` imprime as formas Erlang da entrada, sem gerar arquivos. Nenhum desses modos executa as formas ordinárias da entrada.

```bash
./exil --emit-abstract -e '(+ 10 32)'
./exil --compile --target /tmp/exil-beam samples/basics.exl
```
