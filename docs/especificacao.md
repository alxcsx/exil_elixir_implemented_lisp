# Exil: especificação das mudanças no sistema de tipos

Estado: implementado (03/12/2026).
Contexto histórico: [`docs/relatorio-sistema-de-tipos.md`](relatorio-sistema-de-tipos.md).
Guia de uso com exemplos verificados e limitações conhecidas: [`docs/sistema-de-tipos.md`](sistema-de-tipos.md).

A execução usa código BEAM gerado a partir da AST tipada, inclusive na expansão de macros.

## 1. `Never`

- Primitivo, sem valores. `Never <: T` para todo `T`.
- Em uniões é neutro: `(U Never T) = T`. A união vazia `(U)` é `Never`.
- Uma operação sobre uma expressão `Never` é aceita (o código nunca chega lá).
- Pode ser escrito em anotações.

## 2. Inferência recursiva e referências antecipadas

- Para `def` de `fn` sem `spec`, o tipo recursivo é inferido por restrições (`Core.Infer`):
  os parâmetros e o retorno recebem variáveis de inferência com limites inferiores e
  superiores, e o tipo inferido do corpo precisa ser compatível com as restrições
  impostas pelas chamadas recursivas (caso contrário, erro de definição recursiva
  incompatível).
- Recursão mútua no mesmo módulo é suportada quando as funções possuem `spec` explícita
  (referências antecipadas são permitidas dentro de corpos de `fn`), desde que nenhuma
  expressão de topo invoque uma função antes que todas as definições das quais ela
  depende já tenham sido definidas.

```lisp
(def bad (fn [n] (if (== n 0) "not-an-int" (/ (bad (- n 1)) 2))))
;; erro: definição recursiva incompatível: Str não é subtipo de Int
```

## 3. Tipos de função

### 3.1 O que pode ser chamado

| Tipo do chamado | Regra |
|---|---|
| `(-> [A] B)` | argumento `<: A`; resultado `B` |
| união de funções de mesma aridade | argumento serve a **todas**; resultado é a união dos retornos |
| interseção de funções (sobrecarga) | usa o primeiro membro que aceita os argumentos; ver abaixo para argumentos união |
| `Never` | aceito; resultado `Never` |
| `Unknown`, união com não-função, aridades diferentes | **erro** |

Se nenhum membro aceita sozinho um argumento união, a chamada ainda é válida quando
cada combinação das alternativas é aceita por algum membro; o resultado é a união dos
retornos usados. Assim, `(& (-> [Int] Int) (-> [Float] Float))` aceita um `(U Int Float)`
e é subtipo de `(-> [Num] Num)`.

### 3.2 União, junção e interseção

`(U (-> [Int] Int) (-> [Float] Float)) <: (-> [Num] Num)` é **falso**: um valor que é
apenas `(-> [Int] Int)` não aceita `Float`. O limite comum é calculável:

- junção (supertipo): `(-> [A ∧ C] (B ∨ D))`; no exemplo, `(-> [Never] Num)`, que
  nunca pode ser chamada com um valor;
- a interseção `(& (-> [Int] Int) (-> [Float] Float))` é subtipo de
  `(-> [(U Int Float)] (U Int Float))`.

`Core.Type` expõe `join` e `meet`. Tipos primitivos distintos têm `meet = Never`.

Subtipagem de interseção de funções, aridade 1 (regra de Frisch, Castagna e Benzaken,
*Semantic Subtyping*): `&(sᵢ→tᵢ) <: s→t` se, e somente se, `s <: ∨sᵢ` e, para todo
subconjunto próprio `P` dos índices, `s <: ∨(sᵢ, i∈P)` ou `∧(tᵢ, i∉P) <: t`. Para
aridade maior que 1, aplica-se a regra conservadora: algum membro, sozinho, é subtipo.

### 3.3 Parâmetros sem anotação e sobrecarga

- O primeiro uso de um parâmetro como função cria uma restrição de função sobre a
  variável de inferência do parâmetro.
- Um uso posterior com tipos concretos incompatíveis é **erro**, citando as duas linhas.
- Sobrecarga não é inferida. Ela só existe se declarada no contexto com `spec` e `&`
  ou com a macro `def-overload`. Uma `fn` com essa `spec` é verificada uma vez para cada membro.
- Valores do contexto com tipo união exigem estreitamento (`if` + `is?`, `assert` ou
  `switch`) para operações que não valem para todos os membros.

### 3.4 Sobrecarga com `def-overload` e `&`

Importe `Extra` para declarar uma função com uma assinatura e um corpo por cláusula.

```lisp
(import Extra)
(def-overload describe
  ((-> [Int] Int) [number] (+ number 1))
  ((-> [Str] Str) [text] text))
```

- A macro gera uma `spec` com `&` e uma única `def` com `fn`. Ela testa a tupla dos argumentos com `is?` na ordem das cláusulas e termina em `absurd`.
- As cláusulas têm a mesma aridade e podem dar nomes distintos aos parâmetros. Os tipos dos argumentos devem ser testáveis por `is?`.
- Quando o estreitamento deixa o valor testado com tipo `Never`, aquele ramo não contribui para o tipo do `if`. O verificador ainda checa o ramo e resolve seus nomes.
- Uma `spec` repetida substitui a anterior. Use `&` diretamente para declarar a interseção e escrever o corpo à mão.
- A combinação é a interseção (`&`): a função cumpre **todas** as assinaturas e quem
  chama pode usar qualquer uma. Uma união (`U`) significaria "cumpre alguma delas" e,
  com domínios disjuntos, não poderia ser chamada.
- A `fn` é verificada uma vez para cada assinatura, na ordem de declaração.
- Aridades diferentes são erro. Assinaturas repetidas contam uma vez.
- `def`, `spec` e `def-type` no nível do módulo podem ser redefinidos (sombreamento posicional); dentro da nova definição, `(Type/prev nome)` acessa a definição imediatamente anterior. `Type` é um módulo embutido e admite alias como em `(import Type as Earlier)`.

Identificadores qualificados separam módulo e nome. Em `A/B/c`, o módulo é
`A/B` e o nome é `c`. `/` continua sendo um operador local. Nomes qualificados
de valores, macros e tipos usam a resolução normal de imports e aliases.

## 4. Genéricos

- `def` sem `spec` **generaliza** as variáveis que sobram, preservando limites:
  `(def bad (fn [x] (apply-int x)))` recebe
  `(forall [(A Int)] (-> [(List A)] Int))`.
- Cada uso **instancia** variáveis novas, levando os limites.
- No corpo, a variável é um tipo **rígido**: só é subtipo de si mesma, do seu limite e
  de `Unknown`. Nunca é trocada por `Unknown` e não pode ser chamada mesmo dentro de `fn`
  aninhadas sem anotação.
- Variável sem solução no uso vira `Never` quando só aparece em posição covariante do
  resultado; caso contrário, é erro.
- Quantificação apenas no topo da assinatura (posto 1).
- A travessia de tipos cobre `List`, `Tuple`, `Fn`, `Union`, `Map` e interseção.

## 5. Estreitamento, `assert` e `switch`

### 5.1 Tipos como valores e ascrição

- `(type-of T)` resolve a sintaxe de tipo no escopo do chamador e produz seu descritor.
  `(Reflection/get-type expr)` (após `(import Reflection)`) avalia a expressão e descreve o valor em execução. `(Reflection/type-info tipo)` devolve a AST da sintaxe do tipo com aliases desdobrados um nível (funciona tanto em execução quanto sobre sintaxe de tipo em corpo de macro).
- `(as expr T)` exige estaticamente que a expressão satisfaça `T` e dá tipo `T` ao resultado.
  Uma variável de inferência recebe a restrição. Na BEAM, executa-se somente `expr`.
  Uma expressão do tipo `Unknown` continua precisando de estreitamento antes de `(as expr Int)`.

### 5.2 Primitivas e macros de estreitamento

- `(is? expr T)` (macro do prelúdio sobre `Prelude/matches-type?` e `type-of`): teste em
  execução com resultado `Bool`. `T` deve ser **testável**: `Int`, `Float`, `Str`,
  `Symbol`, `List`, `Tuple`, `Map`, símbolo literal, tupla, mapa e lista de tipos
  testáveis, uniões de membros testáveis, aliases recursivos testáveis e função
  **apenas pela aridade**. `Unknown`, `Never`, interseções e variáveis de tipo
  não são testáveis diretamente.
- `(if (is? x T) a b)`: quando `x` é um identificador, em `a` vale `x : tipo(x) ∧ T` e
  em `b` vale `x : tipo(x) − T`. De `Unknown` não se subtrai nada. Testar a aridade a
  partir de `Unknown` dá `(-> [Never ...] Unknown)`: cada argumento
  precisaria ter tipo `Never`, que não tem valores.
- `(panic mensagem) : Never` (função do prelúdio) aceita uma expressão de tipo `Str`.
- `(absurd x) : Never` (função do prelúdio) exige `x : Never`.

### 5.3 No prelúdio

- `(assert cond msg)`: macro sobre `if` e `panic`; estreita quando `cond` usa `is?`
  sobre um identificador. Fica sempre ligado.
- `(switch x (case [T padrão] corpo...) ...)`: macro que expande para `let` + `as` + `if` + `is?` +
  `let`. Vence o **primeiro** ramo que casa. Um último ramo `(else corpo...)` cobre
  os valores restantes. Sem `else`, o `absurd` final exige exaustividade estática.
  O sujeito é avaliado uma vez. Depois do teste, o ramo passa seu padrão para `let`.

### 5.4 Padrões de `let`

Cada par de `let` associa um identificador ou padrão ao valor de uma expressão.
Padrões aceitam tuplas e mapas aninhados. A tupla precisa ter a aridade exata; o
mapa precisa ter as chaves literais do padrão e pode ter outras. `_` descarta o
valor. O verificador rejeita chaves ausentes, literais usados como padrões e nomes
duplicados no mesmo `let`. Em uma união, todo membro precisa garantir a forma,
e cada variável recebe a união dos tipos possíveis naquela posição.

### 5.5 Macros em anotações

A expansão percorre anotações de `def-type` e `spec` antes da checagem.
Uma macro pode devolver a sintaxe de um tipo ou a AST de uma declaração inteira.
`(gensym)` entrega um identificador fresco para vínculos temporários de macros.

### 5.6 Erros em macros

- Nós gerados por uma macro recebem a linha da **chamada** e o nome da macro.
- A mensagem de erro indica `na linha N (na expansão de <macro>)`.
- Corpos de `def-macro` são verificados pelo `Midfield.Check.TypeChecker` comum (erros no corpo citam
  `(no corpo de <macro>)`).
- `(panic msg)` produz erro de compilação na chamada da macro.
- Um retorno de macro que não é AST (e não convertível por `Core.AST.to_ast/1`) é erro
  de compilação, nunca exceção interna.
- Exaustividade: o erro de `absurd` em um `switch` lista os tipos restantes.

## 6. FFI com checagem de fronteira

- `_ffi` é uma forma do núcleo com checagem de fronteira (§9, §11).
- Uma definição `_ffi` usa a `spec` quando declarada. Sem `spec`, os argumentos e o
  retorno têm tipo `Unknown`. Isso também vale dentro de corpos de macros.
- A `spec` gera checagens em tempo de execução: o **resultado** de cada chamada (incluindo
  valores aninhados em `List`, `Tuple`, `Map` e `Union`) e os argumentos/resultados de
  funções que atravessam a fronteira são testados contra o tipo declarado. Falha produz
  um erro de fronteira que cita o nome, o tipo esperado e o valor recebido.
- Resultado genérico é testado contra o limite da variável. Limitação conhecida: isso
  não prova que o resultado é o mesmo `A` dos argumentos.
- Funções Exil passadas ao lado externo têm a **aridade real** (suportado para aridades
  de 0 a 254; aridade 255 não é suportada) e conferem argumentos e resultado.
- Todo valor função em execução, inclusive o de `_ffi`/`_unsafe_ffi`, conhece sua aridade.

## 7. Erros permitidos em execução

Um programa bem tipado só deve falhar em execução por divisão por zero; domínio de
operador parcial (por exemplo `(** 2 -1)`); `panic`/`assert`; erro de fronteira na FFI;
exceção do código externo; falta de recursos. (A solidez foi
verificada empiricamente por quatro rodadas de auditoria adversarial e testes de
regressão, não por prova formal.)

## 8. Inferência de funções de ordem superior (correção de regressão)

Estado: implementado.

Uma versão intermediária passou a rejeitar programas válidos de ordem superior em relação
à `master`. Parâmetros sem anotação agora recebem **variáveis de inferência** com limites
inferiores e superiores, resolvidos por restrições (`Core.Infer`) e generalizados no `def`
(inspirado em Parreaux, *The Simple Essence of Algebraic Subtyping*, ICFP 2020).

| Programa | Esperado |
|---|---|
| `(def aplica (fn [f x] (f x)))` com `(aplica (fn [n] (+ n 1)) 1)` e `(aplica (fn [s] s) "oi")` | aceito, `{2, "oi"}` |
| `(def compoe (fn [f g] (fn [x] (f (g x)))))` com duas `inc` | aceito, `3` |
| a mesma `compoe` com `g` retornando `Str` e `f` somando | rejeitado na tipagem |
| `(def duas (fn [f x] (f (f x))))` com `(duas (fn [n] (+ n 1)) 1)` | aceito, `3` |
| `(def const (fn [x] (fn [y] x)))`, `(+ ((const 1) "a") 2)` | aceito, `3` |
| `spec mapa (forall [A B] (-> [(-> [A] B) A] B))`, `(mapa (fn [n] (+ n 1)) 1)` | aceito, `2` |
| a mesma `mapa` com segundo argumento `"a"` | rejeitado |
| `(aplica id 1)` somado a 1 e `(aplica id "a")`, com `id` sem `spec` | aceito, `{2, "a"}` |
| `(aplica2 + 1 2)`, com `aplica2` sem `spec` | aceito, `3` |
| `(def n-vezes (fn [f n x] (if (== n 0) x (n-vezes f (- n 1) (f x)))))` | aceito, `8` para dobrar 3 vezes a partir de 1 |
| `(def usa (fn [f] [(f 1) (f "a")]))` | continua rejeitado (posto 1, §3.3) |

A §3.3 continua valendo para tipos concretos incompatíveis; usos que envolvem variáveis
são unificados. Mensagens não mostram nomes internos como `R_T101_0`.

## 9. `_unsafe_ffi` e `_ffi`

Estado: implementado.

**Princípio de projeto:** o menor código possível e nenhuma regra especial. A dificuldade de
usar FFI sem anotação vem do próprio sistema de tipos (`Unknown`), não de uma proibição.

| Forma | Sem `spec` | Com `spec` | Guardas em execução |
|---|---|---|---|
| `_ffi` | aceito: `(-> [Unknown ...] Unknown)` | usa a assinatura | sim, derivadas da assinatura (§6) |
| `_unsafe_ffi` | aceito: `(-> [Unknown ...] Unknown)` | assinatura **confiada** | não: um erro pode surgir mais adiante no código |

- A única diferença principal entre as duas formas são as guardas.
- As duas valem em qualquer lugar, inclusive no corpo de macros.
- Corpos de macro são código comum: o verificador de tipos os confere, e usar um `Unknown`
  exige estreitamento também ali. O retorno da macro continua validado como AST na expansão.
- `_ffi` é uma forma do núcleo com checagem de fronteira.
- **Guia de estilo (não é regra):** prefira declarar `spec` + `_ffi` no topo, fora do lugar de
  uso.

## 10. `Unknown`

`Unknown` é o topo. Todo tipo é subtipo dele. Um valor `Unknown` pode ser
repassado onde se espera `Unknown`, comparado e estreitado com `is?`, `switch`
ou `assert`. Usá-lo onde se espera um tipo concreto exige estreitamento.

Sem `spec`, a FFI retorna `Unknown`. A forma `_ffi` com `spec`
continua aplicando o contrato da fronteira em execução (§6).

Uma possibilidade futura, ainda sem implementação, é a chamada por símbolos
`(call :Module :fn args...)`.

## 11. Núcleo mínimo

Estado: implementado.

- `panic` e `absurd` são funções do prelúdio. `absurd` recebe `Never`.
- `is?` é uma macro sobre um predicado do prelúdio (`Prelude/matches-type?`) implementado
  via `_unsafe_ffi`. A assinatura confiada `(Narrows 0 1)` identifica o argumento que será
  estreitado e o argumento que contém o tipo. Só o `Prelude` embutido pode declarar essa
  assinatura. `type-of` converte a sintaxe de tipos em um descritor. Testar função observa apenas aridade.
- FFI verificada (`_ffi`) instala diretamente a fronteira sobre a função externa. A assinatura declarada é metadado
  dessa função externa, inclusive em sobrecargas. O adaptador de fronteira trata callbacks
  no ABI nativo.
- Corpos de macro passam pelo verificador comum, com nomes resolvidos no escopo
  da definição. A expansão valida o valor retornado como AST.

## 12. Idioma do código

Estado: implementado.

- Identificadores são em inglês: Elixir e Exil, formas internas (`Narrows`,
  `matches-type?`), nomes de tipos e nomes de
  arquivos de amostra e teste.
- Mensagens de erro continuam em português (preservando redações que já existiam na `master`).
- Português aparece também em comentários e na documentação.

Os operadores `/` e `**` aceitam somente `Int`. Sessões longas de REPL ou expansão de macros têm limite de 4096 versões persistentes de módulos na VM.

## 13. Tipos recursivos e limites

Estado: implementado.

- `def-type` é recursivo por padrão (e.g., `(def-type IntList (U :nil {:head Int :tail IntList}))`); a definição anterior permanece acessível apenas via `(Type/prev Nome)`.
- Toda autorreferência deve ser **contrativa** (sob mapa, tupla, `List` ou `->`); `(def-type T T)` e `(def-type T (U T Str))` são erro. Aliases genéricos recursivos só podem referenciar a si mesmos com os mesmos parâmetros.
- `is?` e `switch` aceitam uniões quando todos os membros são testáveis, e desdobram tipos recursivos sob demanda em execução e na fronteira FFI.
- Limites documentados: não há recursão mútua entre `def-type`; tipos sem valor finito (como `{:next T}`) são aceitos; fechamentos (closures) mantêm o vínculo visto no momento da definição.
