# Exil: sistema de tipos e compilação — diagnóstico, opções e recomendações

> **Nota histórica:** este documento registra o diagnóstico inicial do sistema de tipos (03/12/2026), antes das mudanças especificadas em [`docs/especificacao.md`](especificacao.md). Os defeitos listados na seção 2 e a separação `Unknown`/`Dynamic` da seção 3 foram implementados no repositório; apenas o backend Erlang Abstract Format ficou fora deste ciclo. Para o guia atualizado de uso e limitações conhecidas, consulte [`docs/sistema-de-tipos.md`](sistema-de-tipos.md).

Data: 03/12/2026. Contexto: protótipo para uma palestra; mudanças incompatíveis são bem-vindas.

**Como ler as referências.** `[n]` aponta para a seção 9. Cada referência indica se foi
**lida** (página aberta), **localizada** (só resultado de busca) ou **de memória**
(conferir antes de citar na palestra). Os defeitos da seção 2 foram reproduzidos por uma
auditoria independente (agente `agy`, relatório em `.agents/handoff/soundness-audit.md`).

## 1. Resumo das recomendações

| Tema | Recomendação | Base |
|---|---|---|
| `Any` | Dividir em `Unknown` (topo) e `Dynamic` (gradual) | Elixir [1], TypeScript [5] |
| Fronteira `Dynamic` → estático | Checagens rasas inseridas pelo compilador (*transient*) | [12], Shallow Typed Racket [7] |
| FFI | Verificada por padrão; confiada só com marca `unsafe` | Elm [6], Racket [7], Rust [8], Gleam [3][4] |
| `typecase` | Somente tipos testáveis em tempo de execução | guardas da BEAM [2][13] |
| Inferência | Bidirecional; `spec` obrigatória no topo e em recursão | [15] |
| Backend | Erlang Abstract Format + `compile:forms` | [10] |
| Validação | Interpretador × compilado (teste diferencial) | [19] |

## 2. Defeitos confirmados

| # | Sev. | Defeito | Local | Correção sugerida |
|---|---|---|---|---|
| 1 | crítico | Retorno inferido de função recursiva nunca é conferido contra o uso na chamada recursiva | `type_checker.ex:97-126, 585-609` | exigir `spec` em recursão |
| 2 | crítico | É possível chamar `Any`, uniões, interseções e variáveis de tipo sem checar argumentos | `type_checker.ex:1798-1837` | lista positiva de tipos chamáveis |
| 3 | alto | Parâmetro inferido é chamado antes de ser restringido | `type_checker.ex:1664-1674` | chamada gera restrição de função |
| 4 | alto | Limite de `forall` se perde: `(list "x")` passa onde `A <: Int` | `type_checker.ex:585-674, 1664` | instanciar variáveis e propagar limites |
| 5 | alto | `typecase` "exaustivo" falha com função vinda de `_ffi` (aridade 1 em vez de N) | `interpreter.ex:240-271`, `type.ex:293` | ABI de funções com aridade real |
| 6 | alto | `_ffi` sem `spec` aceita tudo; `spec` é aceita sem prova; função Exil passada a `lists:map` quebra | `type_checker.ex:293-306, 1000-1011` | seção 4 |
| 7 | médio | `/` e `**` são parciais, mas tipados como totais | `prelude.exl:16-20` | definir como erro permitido (seção 5.1) |
| 8 | baixo | Inferência ignora `Map`/`Intersection`; imports do pai vazam; macro que retorna não-AST derruba o checker | `type_checker.ex:666-674`, `env.ex:160-181` | corrigir pontualmente |

Exemplo mínimo do defeito 1, aceito pelo checker e quebrado em execução:

```lisp
(def bad (fn [n] (if (== n 0) "not-an-int" (/ (bad (- n 1)) 2))))
(bad 1) ; bad argument in arithmetic expression
```

**Hipóteses ainda não confirmadas** (leitura de código): `Type.substitute` troca variável
sem substituição por `Any` (`type.ex:225`); uma variável repetida em `[T T]` pode ser
alargada para união (`type.ex:161`); revisar `overlap?` entre listas (`type.ex:114`).

## 3. `Unknown` e `Dynamic`

Hoje `:Any` faz dois papéis: topo da hierarquia e "não verifique". Os defeitos 2 e 6 vêm
dessa mistura.

### 3.1 Semântica proposta

| Operação | `Unknown` (topo) | `Dynamic` (gradual) |
|---|---|---|
| `T` onde se espera ele | sempre | sempre |
| Ele onde se espera `T` | erro; exige estreitamento | aceito, com checagem inserida |
| Chamar, somar, acessar campo | erro; exige estreitamento | aceito, com checagem inserida |
| `typecase` / predicado | estreita para `T` | estreita para `T` (dali em diante é estático) |
| Origem | anotação; entradas genéricas (`==`, `type-of`) | **apenas** anotação explícita ou FFI declarada assim |

- `Unknown` corresponde ao `unknown` do TypeScript [5] e ao `term()` do Elixir [1].
- `Dynamic` descende da tipagem gradual de Siek e Taha [11].
- **Regra de implementação:** `Dynamic` não entra em `subtype?`. Crie uma relação separada,
  `consistente?`, que não é transitiva [11]. Se `Dynamic` for ao mesmo tempo topo e fundo
  de uma subtipagem transitiva, todo tipo vira subtipo de todo tipo.

### 3.2 Opções para tornar `Dynamic` seguro

| Opção | Como funciona | Quem usa | Prós | Contras |
|---|---|---|---|---|
| A. Apagamento | Tipos somem; nenhuma checagem | TypeScript; "Optional" no Racket [7] | trivial | não é *sound* |
| B. Apagamento seguro | Sem checagens extras; usa as que a VM e as guardas já fazem ("setas fortes") | Elixir [1][2][13] | custo zero, *sound* | análise de guardas é difícil |
| C. *Transient* (rasa) | Checa só o construtor na fronteira e em cada leitura | Reticulated Python [12]; Shallow Typed Racket [7] | simples, vira guarda Erlang | erro pode surgir longe da origem |
| D. Contratos profundos | Envolve valores e funções em *proxies*, com atribuição de culpa | Typed Racket (Deep) [7], teoria em [14] | garantias fortes e boa mensagem | caro em alguns programas [16]; complexo |

**Recomendação: C agora, B como evolução.** C é gerável diretamente no Abstract Format.
O próprio trabalho sobre *transient* argumenta que *proxies* dificultam a segurança em
"mundo aberto", quando o código compilado convive com código não tipado [12]. Por isso,
funções exportadas também devem checar seus parâmetros na entrada.

Observações para a palestra:

- No Elixir, `dynamic()` é uma *faixa* de tipos que pode ser refinada, e não um simples
  "vale tudo" [1].
- No eqWAlizer, `dynamic()` é compatível com tudo e pode ser introduzido automaticamente
  [9]. Exil deve evitar essa introdução implícita.
- Critério de qualidade: a *gradual guarantee*, segundo a qual mudar apenas anotações não
  deve alterar o comportamento de um programa, salvo por erros de tipo [11].

## 4. FFI confiável: repertório

| Linguagem | Declaração | O que é verificado | Lição |
|---|---|---|---|
| Gleam | `@external` com tipos obrigatórios | os usos; **não** a implementação [3] | confiança explícita; recomenda evitar e testar mais |
| Gleam (decoders) | recebe `Dynamic` e decodifica | formato do dado em execução, com erro como valor [4] | parsear em vez de confiar |
| OCaml | `external nome : tipo = "c"` | nada no lado C [17] | modelo clássico de confiança total |
| Rust 2024 | `unsafe extern`, itens `safe`/`unsafe` | nada; o autor assume a responsabilidade [8] | tornar a confiança visível e auditável |
| Elm | *flags* e *ports* | *flags* são conferidas e falham cedo [6] | checagem gerada a partir do tipo |
| Typed Racket | `require/typed` | contratos (Deep), formas (Shallow) ou nada (Optional) [7] | o nível de garantia pode ser escolhido |

### 4.1 Opções para Exil

- **F1 — confiada (Gleam/OCaml).** O que existe hoje, mas sem exigir `spec`.
- **F2 — confiada e marcada (Rust).** Só compila com `unsafe`.
- **F3 — retorna `Unknown` (decoders).** O usuário estreita com `typecase`.
- **F4 — verificada pelo compilador (Elm/Racket Shallow).** A assinatura gera a checagem.

**Recomendação: F4 por padrão, F3 para formatos complexos, F2 como exceção.**

```lisp
;; F4: o compilador gera a guarda sobre o retorno
(extern tamanho (:erlang :byte_size) (-> [Str] Int))

;; F3: nada é prometido
(extern consultar (:ets :lookup) (-> [Symbol Unknown] Unknown))

;; F2: confiança declarada, com justificativa
(unsafe-extern + (:erlang :+) (forall [(A Num)] (-> [A A] A))
  "BIF: fecha sobre Int e sobre Float")
```

A sintaxe é uma proposta. Regras associadas:

1. `_ffi` deixa de ser uma expressão e vira declaração de topo (resolve o defeito 5 e
   simplifica o backend).
2. Argumentos de ordem superior são adaptados para a aridade real (defeito 6).
3. Funções vindas de fora só podem ter aridade checada; argumentos e retorno são
   conferidos a cada chamada.
4. Exceções do código externo são um resultado permitido e documentado.
5. O prelúdio concentra os `unsafe-extern`, formando uma base confiável pequena.

## 5. Outros pontos de melhoria

### 5.1 Definir "*sound*"

Adote a formulação de progresso e preservação [14b]: um programa bem tipado não "trava".
Liste os erros permitidos: divisão por zero, domínio de `**`, falha de checagem na
fronteira (`Dynamic`/FFI), exceção externa e falta de recursos. Todo o resto é *bug*.

Opcional, e forte para a palestra: formalizar um núcleo pequeno e enunciar o teorema, sem
precisar mecanizar a prova.

### 5.2 Inferência

| Opção | Prós | Contras |
|---|---|---|
| Atual (variáveis inferidas ad hoc) | já existe | origem dos defeitos 1, 3 e 4 |
| **Bidirecional** [15] (recomendada) | regras claras, bons erros, convive com subtipagem | mais anotações |
| Hindley–Milner [18] | quase sem anotações | casa mal com uniões e subtipagem |
| Subtipagem algébrica (MLsub) [20] | infere com subtipagem | implementação sofisticada |

Exija `spec` em definições de topo; infira `let` e `fn` anônimas a partir do contexto.

### 5.3 Uniões, interseções e estreitamento

- **Curto prazo:** poucas regras sintáticas e conservadoras; na dúvida, rejeitar.
- **Longo prazo:** tipos conjuntistas com subtipagem semântica, base do Elixir [13].
- **Estreitamento:** tipagem por ocorrência, como no Typed Racket [21].

### 5.4 `typecase` e `<:`

Em execução, a BEAM não distingue `(List Int)` de `(List Str)` em `[]`, nem assinaturas
de funções. Permita somente tipos testáveis: primitivos, símbolos, tuplas, mapas de campos
testáveis, listas (com percurso O(n)) e função **por aridade**. Com isso, `FunctionValue`
e a dependência de `Core.Type` em execução podem desaparecer.

### 5.5 Genéricos

Instancie variáveis novas a cada uso, confira os limites e rejeite variável sem solução em
vez de convertê-la em `Any`. Referência de quantificação limitada: [18b].

### 5.6 Macros

Expanda antes da checagem (como hoje), valide que o retorno é uma AST e produza erro de
compilação caso contrário. Higiene pode ficar fora do escopo, desde que declarado.

## 6. Pipeline até o Abstract Format

### 6.1 Alvo

| Alvo | Observação |
|---|---|
| Código-fonte Erlang | legível; Gleam usou essa rota [22] |
| **Abstract Format** (recomendado) | documentado e recomendado a implementadores [10]; mantém linhas |
| Core Erlang | formato dos arquivos não documentado e sujeito a mudança [10] |

### 6.2 Arquitetura proposta

```text
fonte → parse → módulos → macros → desugar
      → resolução de nomes
      → checagem (produz IR tipada, com checagens explícitas)
      → conversão para Abstract Format
      → compile:forms(Forms, [binary, return_errors, debug_info])
      → carga na VM / arquivo .beam
```

### 6.3 Bloqueios atuais

| Bloqueio | Solução |
|---|---|
| Toda `fn` vira função de 1 argumento (lista) | aridade real; variádicas resolvidas na chamada |
| `_ffi` cria *closure* em execução | `mod:fun(...)` ou `fun mod:fun/N` |
| Nomes não resolvidos | passe que marca local, função local ou remota |
| `if` trata apenas `false` e `nil` como falso | exigir `Bool` no núcleo e gerar `case` |
| `let` permite sombreamento | renomear variáveis (alfa-conversão) |
| `def` de valor não-função | aceitar só constantes ou gerar função de aridade 0 |
| AST tipada incompleta | todo nó da IR carrega seu tipo |
| `Bool` é `:true`/`:false` com tipo declarado no prelúdio | tornar `Bool` primitivo do núcleo |
| `Str` é binário Elixir | gerar binários, não *charlists* |

## 7. Roteiro

| Fase | Entrega | Pronto quando |
|---|---|---|
| 0 | `docs/especificacao.md`: núcleo, tipos, subtipagem, consistência, erros permitidos | toda regra tem um exemplo |
| 1 | `Unknown`/`Dynamic`; chamabilidade estrita; `spec` obrigatória | defeitos 1–4 viram testes de rejeição |
| 2 | `extern` / `unsafe-extern`; `typecase` restrito | defeitos 5–6 fechados |
| 3 | IR tipada e resolução de nomes | interpretador executa a IR |
| 4 | Backend Abstract Format | `--compile` roda todos os `samples/` |
| 5 | Checagens *transient* e teste diferencial | mesmas saídas nos dois backends |

Como ampliação, gerar programas bem tipados aleatórios para procurar falhas no compilador
[23].

Sugestão de narrativa para a palestra: um programa que passa e quebra (defeito 1) → o que
significa *sound* → `Unknown` × `Dynamic` → a fronteira FFI → código BEAM gerado com as
guardas visíveis.

## 8. Decisões em aberto

1. `Dynamic`: *transient* (recomendado) ou contratos profundos?
2. `spec` obrigatória em todo topo (recomendado) ou só em recursão?
3. `if` exige `Bool` (recomendado) ou mantém valores "verdadeiros"?
4. `typecase` sobre assinaturas de função: remover (recomendado) ou manter com *wrappers*?
5. O interpretador continua como referência semântica (recomendado) ou é descartado?

## 9. Referências

Lidas:

- [1] Elixir, *Gradual set-theoretic types*. https://hexdocs.pm/elixir/gradual-set-theoretic-types.html
- [2] Elixir, *Strong arrows* (2023). https://elixir-lang.org/blog/2023/09/20/strong-arrows-gradual-typing/
- [3] Gleam, *Externals*. https://gleam.run/documentation/externals/
- [4] Gleam, `gleam/dynamic/decode`. https://gleam-stdlib.hexdocs.pm/gleam/dynamic/decode.html
- [5] TypeScript Handbook, `unknown` (conferido por resumo da página). https://www.typescriptlang.org/docs/handbook/2/functions.html
- [6] Elm Guide, *Flags* e *Ports*. https://guide.elm-lang.org/interop/flags.html · https://guide.elm-lang.org/interop/ports.html
- [7] Typed Racket Guide, *Typed-Untyped Interaction*. https://docs.racket-lang.org/ts-guide/typed-untyped-interaction.html
- [8] Rust Edition Guide, *unsafe extern*. https://doc.rust-lang.org/edition-guide/rust-2024/unsafe-extern.html
- [9] eqWAlizer, *Gradual typing*. https://whatsapp.github.io/erlang-language-platform/docs/eqwalizer/reference/gradual
- [10] Erlang/OTP, módulo `compile`. https://www.erlang.org/doc/apps/compiler/compile.html
- [11] Siek, Vitousek, Cimini, Boyland, *Refined Criteria for Gradual Typing*, SNAPL 2015 (resumo). https://drops.dagstuhl.de/entities/document/10.4230/LIPIcs.SNAPL.2015.274
- [13] Castagna, Duboc, *Guard Analysis and Safe Erasure Gradual Typing* (resumo). https://arxiv.org/abs/2408.14345

Localizadas (resultado de busca):

- [12] Vitousek, Swords, Siek, *Big Types in Little Runtime*, POPL 2017. https://popl17.sigplan.org/details/POPL-2017-papers/35/Big-Types-in-Little-Runtime-Open-World-Soundness-and-Collaborative-Blame-for-Gradual
- [14] Wadler, Findler, *Well-Typed Programs Can't Be Blamed*, ESOP 2009. https://www.cs.northwestern.edu/~robby/pubs/papers/esop2009-wf.pdf
- [14b] Wright, Felleisen, *A Syntactic Approach to Type Soundness*, 1994.
- [15] Dunfield, Krishnaswami, *Bidirectional Typing*. https://arxiv.org/abs/1908.05839
- [16] Takikawa et al., *Is Sound Gradual Typing Dead?*, POPL 2016. https://popl16.sigplan.org/details/POPL-2016-papers/19/Is-Sound-Gradual-Typing-Dead-
- [17] Manual OCaml, *Interfacing C with OCaml* (a ausência de verificação é inferência a partir do mecanismo). https://ocaml.org/manual/intfc.html
- [21] Tobin-Hochstadt, Felleisen, *Logical Types for Untyped Languages*, ICFP 2010. https://arxiv.org/abs/1106.2575
- [22] Gleam, discussão sobre a geração de Erlang. https://github.com/gleam-lang/gleam/discussions/1317 — uma fonte secundária diz que a versão 1.19 passou a gerar *abstract forms*; confirmar nas notas oficiais.

De memória (**conferir antes de citar**):

- [18] Damas, Milner, *Principal type-schemes for functional programs*, POPL 1982.
- [18b] Pierce, *Types and Programming Languages*, 2002 (quantificação limitada).
- [19] McKeeman, *Differential Testing for Software*, 1998.
- [20] Dolan, Mycroft, *Polymorphism, Subtyping, and Type Inference in MLsub*, POPL 2017.
- [23] Pałka et al., *Testing an Optimising Compiler by Generating Random Lambda Terms*, AST 2011.
