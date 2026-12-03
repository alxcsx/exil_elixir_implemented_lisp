# Exil: especificação da linguagem e do sistema de tipos

Guia prático com exemplos executáveis e saídas reais: [`docs/sistema-de-tipos.md`](sistema-de-tipos.md).

A execução compila a AST tipada para Erlang Abstract Format e carrega bytecode na BEAM, inclusive na expansão de macros.

## 1. Tipos, reticulado e operações

- **Primitivos:** `Int`, `Float`, `Str` (binário Elixir/Erlang), `Symbol`, `Unknown` (topo) e `Never` (fundo).
- **Símbolos literais:** `:true`, `:false`, `:ok`, etc. No `Prelude`, `Bool` é `(U :true :false)` e `Num` é `(U Int Float)`.
- **Coleções e estruturas:** `(List T)`, tuplas `[T1 T2 ...]` e mapas `{:chave Tipo ...}` com subtipagem estrutural por largura (campos extras são aceitos).
- **`Unknown`:** todo tipo é subtipo de `Unknown`. Operar sobre `Unknown` exige estreitamento explícito (`is?`, `switch` ou `Extra/assert`).
- **`Never`:** tipo vazio; `Never <: T` para todo `T`. É neutro em uniões (`(U Never T) = T`) e `(U)` equivale a `Never`. Operações sobre expressões `Never` são aceitas.
- **Álgebra de tipos (`Core.Type`):** uniões `(U ...)`, interseções `(& ...)`, `join` e `meet`. Primitivos distintos têm `meet = Never`.

## 2. Funções, chamabilidade e sobrecarga

### 2.1 Chamabilidade

| Tipo do chamado | Regra |
|---|---|
| `(-> [A] B)` | argumento `<: A`; resultado `B` |
| união de funções de mesma aridade | argumento serve a **todas**; resultado é a união dos retornos |
| interseção de funções (sobrecarga) | primeiro membro que aceita os argumentos; ver abaixo para argumento união |
| `Never` | aceito; resultado `Never` |
| `Unknown`, não-função ou aridades distintas | erro estático |

Se nenhum membro aceita sozinho um argumento união, a chamada é válida quando cada combinação das alternativas é aceita por algum membro; o resultado une os retornos usados.

### 2.2 União, interseção e subtipagem de funções

- `(U (-> [Int] Int) (-> [Float] Float)) <: (-> [Num] Num)` é **falso** (sua junção é `(-> [Never] Num)`).
- `(& (-> [Int] Int) (-> [Float] Float)) <: (-> [Num] Num)` é **verdadeiro**.
- Para aridade 1, `&(sᵢ→tᵢ) <: s→t` segue a subtipagem semântica (Frisch, Castagna e Benzaken): `s <: ∨sᵢ` e, para todo subconjunto próprio `P` dos índices, `s <: ∨(sᵢ, i∈P)` ou `∧(tᵢ, i∉P) <: t`. Para aridade maior que 1, vale a regra conservadora (algum membro sozinho é subtipo).

### 2.3 Sobrecarga (`&` e `Extra/def-overload`)

- Sobrecarga não é inferida: declara-se com `spec` + `&` ou com `(import Extra)` e `def-overload`.
- Uma `fn` com assinatura `&` é checada uma vez por membro, na ordem de declaração. Aridades diferentes são erro; assinaturas repetidas contam uma vez.
- `Extra/def-overload` expande para uma `spec` com `&` e uma única `fn` que testa a tupla de argumentos com `is?` em ordem e termina em `Prelude/absurd`.
- Quando o estreitamento torna um ramo inalcançável (`Never`), o verificador ainda checa o ramo, mas ignora seu tipo no resultado do `if`.
- No backend (`Backend.Emitter`), variantes que geram o mesmo código Erlang compartilham um único corpo BEAM; variantes distintas usam despacho em execução (`Backend.Runtime.dispatch_overload/2`).

### 2.4 Sombreamento e nomes qualificados

- `def`, `spec` e `def-type` no topo do módulo admitem redefinição posicional. Uma nova `spec` substitui a anterior.
- Dentro da nova definição, `(Type/prev Nome)` acessa o vínculo imediatamente anterior. `Type` é embutido e aceita alias (`(import Type as Earlier)`).
- Identificadores qualificados separam módulo e nome: em `A/B/c`, o módulo é `A/B` e o nome é `c`. `/` sozinho permanece operador local.

## 3. Genéricos (`forall`)

- Quantificação apenas no topo da assinatura (posto 1). Variáveis aceitam limite superior, como `(forall [(A Int)] (-> [(List A)] Int))`.
- `def` sem `spec` generaliza variáveis remanescentes preservando limites. Cada uso instancia variáveis novas com seus limites.
- No corpo, variáveis de `forall` são **rígidas**: são subtipo apenas de si mesmas, do seu limite e de `Unknown`; nunca viram `Unknown` e não podem ser chamadas.
- Variável sem solução no uso vira `Never` se ocorrer apenas em posição covariante do retorno; caso contrário, é erro.

## 4. Inferência, recursão e referências antecipadas

- Parâmetros sem anotação recebem variáveis de inferência com limites inferiores e superiores, resolvidas por restrições (`Core.Infer`, inspirado em *Simple-sub*, Parreaux, ICFP 2020).
- O primeiro uso de um parâmetro como função impõe uma restrição de função; usos incompatíveis com tipos concretos geram erro citando ambas as linhas.
- Em `def` de `fn` recursiva sem `spec`, o tipo do corpo deve satisfazer as restrições impostas pelas chamadas recursivas.
- Recursão mútua no mesmo módulo exige `spec` explícita (referências antecipadas valem em corpos de `fn`). Expressões de topo não podem invocar uma função antes que todas as dependências dela existam (`Midfield.Check.DefinitionReadiness`).

## 5. Estreitamento, ascrição, padrões e `switch`

- **`(type-of T)`:** resolve a sintaxe de tipo no escopo do chamador em um descritor.
- **`(Reflection/get-type expr)`:** descreve o tipo observado do valor em execução.
- **`(Reflection/type-info tipo)`:** devolve a AST da sintaxe do tipo com aliases desdobrados um nível (em execução ou em macro).
- **`(as expr T)`:** exige `tipo(expr) <: T` na compilação e atribui tipo `T` ao resultado. Na BEAM, executa apenas `expr` (não é cast).
- **`(is? expr T)`:** macro do `Prelude` sobre `Prelude/matches-type?` com assinatura confiada `(-> [Unknown Unknown] (Narrows 0 1))`. Apenas o `Prelude` embutido pode declarar `Narrows`.
- **Tipos testáveis em `is?`:** `Int`, `Float`, `Str`, `Symbol`, `List`, `Tuple`, `Map`, símbolo literal, tuplas, mapas, listas (percurso O(n)) e uniões de tipos testáveis, aliases recursivos testáveis e funções **apenas por aridade**. `Unknown`, `Never`, interseções e variáveis de tipo não são testáveis diretamente.
- **Refinamento em `if`:** em `(if (is? x T) a b)` com identificador simples `x`, vale `tipo(x) ∧ T` em `a` e `tipo(x) \ T` em `b` (nada se subtrai de `Unknown`). Testar aridade a partir de `Unknown` produz `(-> [Never ...] Unknown)`.
- **`(Extra/assert cond msg)`:** expande para `if` + `Prelude/panic`; estreita `cond` nas expressões seguintes.
- **`(switch x (case [T padrão] corpo...) ...)`:** expande para `let` + `as` + `if` + `is?` + `let`. Avalia `x` uma vez; vence o primeiro ramo compatível. Sem `(else corpo...)`, verifica exaustividade via `as` e `Prelude/absurd`.
- **Padrões de `let`:** aceitam tuplas e mapas aninhados e `_`. Exigem aridade exata em tuplas e presença das chaves literais em mapas (inclusive em todos os membros de uma união). Rejeitam chaves ausentes, literais como padrão e nomes duplicados.

## 6. Macros e diagnósticos

- Macros expandem antes da checagem de tipos, tanto em expressões quanto em anotações de `def-type` e `spec`.
- Corpos de `def-macro` passam pelo `Midfield.Check.TypeChecker` no escopo da definição (erros citam `(no corpo de <macro>)`).
- Nós gerados carregam a linha da chamada e o nome da macro (`na linha N (na expansão de <macro>)`).
- Higiene automática está fora do escopo; use `(gensym)` para vínculos temporários.
- `(panic msg)` durante a expansão vira erro de compilação; retorno que não é AST (nem convertível por `Core.AST.to_ast/1`) também é erro de compilação.

## 7. Fronteira FFI (`_ffi` e `_unsafe_ffi`)

| Forma | Sem `spec` | Com `spec` | Guardas em execução |
|---|---|---|---|
| `_ffi` | `(-> [Unknown ...] Unknown)` | usa a assinatura | sim (retorno, aninhados e callbacks) |
| `_unsafe_ffi` | `(-> [Unknown ...] Unknown)` | assinatura confiada | não |

- Ambas funcionam em qualquer posição, inclusive em corpos de macro.
- `_ffi` valida o resultado retornado (incluindo elementos de `List`, `Tuple`, `Map` e `Union`) e adapta callbacks Exil com **aridade real** (`0..254`; aridade `255` não é suportada).
- Retorno genérico em `_ffi` é conferido apenas contra o limite da variável de tipo (não prova identidade com o tipo concreto do argumento).

## 8. Núcleo mínimo e biblioteca padrão

| Camada | Formas / Módulos | Papel |
|---|---|---|
| Núcleo executável | `fn`, `let`, `def`, `if`, `_ffi`, `_unsafe_ffi` | Escopos, ramificação com estreitamento e fronteira externa. |
| Compilação e expansão | `spec`, `def-type`, `forall`, `->`, `U`, `&`, `<:`, `type-of`, `as`, `def-module`, `import`, `def-macro`, `quote`, `unquote`, `unquote-splicing` | Tipos, módulos e metaprogramação antes da emissão. |
| `Prelude` (padrão) | `Bool`, `Num`, operadores aritméticos/relacionais, `panic`, `absurd`, `matches-type?`, `is?`, `switch`, `defn`, `gensym` | Base confiável embutida (única com `Narrows`). |
| `Extra` (import) | `def-overload`, `assert`, `not`, `**` | Macros e utilitários opcionais. |
| `List` (import) | `list`, `head`, `tail`, `length`, `append` | Operações de listas. |
| `Reflection` (import) | `get-type`, `type-info`, `instance-of?` | Inspeção de tipos em execução e em macros. |
| `Ast` / `Switch` | Construtores/acessores de `Core.AST` e implementação de `switch` | Suporte à metaprogramação e biblioteca padrão. |

## 9. Tipos recursivos

- `def-type` é recursivo por padrão; `(Type/prev Nome)` acessa a definição anterior.
- Toda autorreferência deve ser **contrativa** (sob mapa, tupla, `List` ou `->`). Aliases genéricos recursivos só podem referenciar a si mesmos com os mesmos parâmetros.
- Subtipagem é coindutiva; `is?`, `switch` e a fronteira FFI desdobram tipos recursivos sob demanda.
- **Limites:** sem recursão mútua entre `def-type`; tipos sem valor finito (como `{:next T}`) são aceitos; fechamentos mantêm o vínculo visto na definição.

## 10. Compilação BEAM e contrato de execução

- `Backend.Compiler` emite Erlang Abstract Format (mantendo linhas da AST), compila com `:compile.forms/2` e carrega com `:code.load_binary/3`. `--compile --target DIR` grava `.beam` exportando `init/1` (requer `Backend.Runtime`).
- Sessões longas (REPL/macros) têm limite de **4096 versões persistentes** de módulos na VM.
- **Erros permitidos em execução:** divisão por zero (`/` com `0`); domínio de operadores parciais (`/` e `Extra/**` aceitam apenas `Int`, e `(Extra/** 2 -1)` falha); `panic` ou `Extra/assert`; erro de fronteira em `_ffi`; quebra de contrato em `_unsafe_ffi`; exceção externa; falta de recursos.
- **Solidez:** qualquer outra falha de tipo em execução é defeito do verificador. A solidez não é provada formalmente.
- **Extensão futura não implementada:** chamada dinâmica por símbolos `(call :Module :fn args...)`.

## 11. Convenções de idioma

- Identificadores, tipos, formas internas e nomes de arquivos de código/teste são em inglês.
- Mensagens de erro, comentários e documentação são em português.
