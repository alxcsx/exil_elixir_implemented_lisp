# Módulos, expansão de macros e normalização

## Descoberta e ordem dos módulos

[`Discover`](../modules/discover.ex) indexa os arquivos `.exl` da raiz e da biblioteca padrão. [`Identify`](../modules/identify.ex) separa `def-module` das formas soltas. [`Plan`](../modules/plan.ex) resolve imports por nome e, em scripts, também por caminho; [`Order`](../modules/order.ex) ordena os módulos do mesmo arquivo. Dependências externas entram no plano antes de quem as importa, e ciclos internos ou entre arquivos são rejeitados.

## Definição e expansão de macros

[`Definition`](definition.ex) registra `def-macro` no escopo. [`Expander`](expander.ex) passa os argumentos como nós da AST, sem avaliá-los, e expande o resultado novamente se houver outras chamadas de macro. Isso também vale para sintaxe em `spec` e `def-type`. Os nós gerados recebem a linha da chamada e o nome da macro quando há informação de linha.

```mermaid
sequenceDiagram
  participant Expand as MacroExpander
  participant Env as Core.Env
  participant Check as TypeChecker
  participant Engine as Motor configurado
  Expand->>Env: Registrar definição da macro
  Expand->>Check: Verificar corpo no escopo da definição
  Check-->>Expand: Corpo tipado
  Expand->>Env: Guardar corpo tipado
  Expand->>Env: Resolver macro ao encontrar uma chamada
  Env-->>Expand: Corpo tipado e parâmetros
  Expand->>Engine: Avaliar corpo com argumentos em AST
  Engine-->>Expand: Valor para converter em AST
  Expand->>Expand: Anotar a origem e continuar a expansão
```

## `quote`, `unquote` e `unquote-splicing`

[`Quote`](quote.ex) traduz um molde `quote` em chamadas aos construtores de AST. `unquote` avalia uma expressão e insere o resultado convertido em um nó; `unquote-splicing` insere os elementos de uma lista ou tupla como parte de uma lista ou tupla do molde. Não há higiene automática; `gensym` cria identificadores temporários únicos.

## Execução de código durante a expansão

[`MacroExpander`](macro_expander.ex) normaliza e verifica o corpo da macro no escopo da definição antes de executá-lo via `Core.Engine.eval/2` no motor configurado. Definições já processadas podem ser avaliadas sob demanda quando a macro consulta seus valores. Uma falha na avaliação ou um resultado não convertível em AST interrompe a expansão.

## Normalização (`Desugar`)

Após a expansão do módulo, [`Desugar`](../desugar/desugar.ex) remove o `|` de parâmetros variádicos de `fn` e registra o número de parâmetros fixos em `meta.variadic` na tupla de parâmetros. O separador só pode aparecer imediatamente antes do parâmetro final.
