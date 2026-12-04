# Core (AST, ambientes, inferência e tipos)

## AST

[`Core.AST`](ast.ex) define os nós de módulo, literal, identificador, lista, tupla e mapa. Cada nó tem `meta` para dados como a linha de origem e as anotações do verificador. [`SourceFormatter`](source_formatter.ex) renderiza as formas para inspeção.

```mermaid
classDiagram
  class ASTModule {
    name
    body
    meta
  }
  class Env {
    vars
    types
    macros
    runtime_env
  }
  class RuntimeEnv {
    vars
    defs
    imports
  }
  class Engine {
    run(ast, env)
    eval(ast, env)
    with_expansion_cache(callback)
  }
  Env --> RuntimeEnv : estado de execução
  Engine ..> ASTModule : executa
  Engine ..> Env : recebe
  Engine ..> RuntimeEnv : recebe
```

## Ambientes (`Env` e `RuntimeEnv`)

[`Core.Env`](env.ex) guarda vínculos estáticos, macros, tipos, imports e aliases. [`Core.RuntimeEnv`](runtime_env.ex) guarda valores locais e definições por módulo e usa os imports e aliases do ambiente de compilação nas buscas em execução.

## Representação e formatação de tipos

[`Core.Type`](type.ex) usa átomos para tipos primitivos e tuplas etiquetadas para os estruturados. Por exemplo, `{:List, :Int}` é formatado como `(List Int)` por [`Core.Type.Format`](type/format.ex). `join` e `meet` calculam supertipos e subtipos comuns.

## Subtipagem e tipos recursivos

[`Subtype`](type/subtype.ex) aceita campos extras em mapas e compara funções de mesma aridade com parâmetros contravariantes e retorno covariante. `Never` é subtipo de todo tipo; `Unknown` é supertipo de todo tipo. Tipos recursivos usam `Rec` e `Self`; a comparação desdobra os tipos conforme necessário e aceita pares já visitados.

## Estreitamento

[`Narrow`](type/narrow.ex) calcula os padrões que `is?` consegue testar. Para funções, só a aridade é observável. `refine` aproxima a interseção com o padrão e `subtract` remove as alternativas inteiramente cobertas por ele; subtrair de `Unknown` mantém `Unknown`.

## Inferência por restrições

[`Core.Infer`](infer.ex) propaga limites inferiores e superiores para variáveis inferidas e detecta conflitos. Variáveis declaradas com `forall` são rígidas ao verificar o corpo: não são resolvidas como variáveis de inferência.

## Contrato do motor

[`Core.Engine`](engine.ex) seleciona a implementação pela configuração `:exil, :engine`. `run/2` executa a AST tipada e retorna resultado e ambiente ou erro; `eval/2` devolve o par valor–ambiente e também é usado pelas macros. `with_expansion_cache/1` delimita o cache da expansão. Os callbacks `abstract/1` e `artifact/1` são opcionais.
