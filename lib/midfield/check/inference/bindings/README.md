# Vínculos

```mermaid
flowchart TD
  A["Nó e ambiente"] --> B["Consulta vínculo existente ou infere sua forma"]
  B --> C["Acrescenta informação de assinatura ou FFI quando aplicável"]
  C --> D["Mapa com tipo e aridade"]
```

| Arquivo | Função |
| --- | --- |
| [`binding.ex`](binding.ex) | Resolve vínculos, registra parâmetros e monta assinaturas de chamada. |
| [`inference.ex`](inference.ex) | Infere vínculos para `fn`, `let`, `if`, mapas e testes de subtipo. |
| [`ffi.ex`](ffi.ex) | Extrai o destino externo e registra a conversão de argumentos de FFI. |

`x` resolve para o vínculo local com tipo `Int`.

```exil
(let [x 42] x)
```

## Campos do mapa de vínculo

O checker usa esse mapa em `Env.vars`, `Env.defs` e `:checked_binding`.

| Campo | Conteúdo |
| --- | --- |
| `:type` | Tipo canônico de `Core.Type` |
| `:arity` | Inteiro, `{:at_least, n}` ou `:unknown` |
| `:signature` | Assinatura opcional com argumentos, resultado e possíveis variáveis e limites |
| `:scheme` | Esquema opcional de `Core.Infer.generalize/1` |
| `:ffi_unwrap` | Marca opcional para extrair o valor de argumentos `{:AstLiteral, t}` na FFI |
| `:definition_key`, `:definition_dependencies` | Chave `{module, name}` e dependências de uma definição de módulo |
