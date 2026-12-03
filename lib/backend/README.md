# Backend BEAM

`Backend.Emitter` baixa a AST tipada de `Midfield.Check.TypeChecker` para o
[formato abstrato Erlang](https://www.erlang.org/docs/25/apps/erts/absform.html).
`Backend.Compiler` compila as formas com `:compile.forms`, carrega o módulo
e executa a inicialização na ordem da fonte. Os corpos das funções Exil são
funções BEAM, com captura léxica. `Backend.Runtime` concentra os valores função,
as chamadas, as guardas e a fronteira Elixir/Erlang.

Módulos que não criam fechamentos usam slots reutilizáveis, inclusive durante a
expansão de macros. Um fechamento que sobrevive a uma entrada do REPL mantém
sua versão do código. O cache reutiliza código idêntico e limita a 4096 as
versões persistentes no mesmo VM. IDs de inferência são dados de invocação
para que sua numeração não crie versões de código distintas.

`--emit-abstract` exibe as formas; `--compile --target DIR` gera os artefatos `.beam`
sem rodar a inicialização do programa. Os arquivos exportam `init/1`, que
recebe um `Core.RuntimeEnv` com as dependências e o Prelude inicializados,
devolve o resultado com o ambiente atualizado e requer `Backend.Runtime` na BEAM.
