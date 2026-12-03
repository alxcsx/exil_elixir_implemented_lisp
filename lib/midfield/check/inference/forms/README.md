# Formas

```mermaid
flowchart TD
  A["Nó selecionado pelo TypeChecker"] --> B["Checa a forma e suas subexpressões"]
  B --> C["Anota tipos, vínculos ou assinaturas"]
  C --> D["Nó reescrito e ambiente resultante"]
```

| Arquivo | Função |
| --- | --- |
| [`def.ex`](def.ex) | Checa definições de módulo e registra o vínculo final. |
| [`def_type.ex`](def_type.ex) | Registra novos tipos e disponibiliza a definição anterior quando existe. |
| [`fn.ex`](fn.ex) | Infere tipos de parâmetros e a assinatura da função. |
| [`let.ex`](let.ex) | Checa valores e introduz vínculos locais. |
| [`if.ex`](if.ex) | Checa os ramos com ambientes estreitados e combina seus tipos. |
| [`literal.ex`](literal.ex) | Checa dados e resolve identificadores como valores. |
| [`type_forms.ex`](type_forms.ex) | Trata `_type` e `<:` e resolve a definição anterior para o vínculo embutido `Type/prev`. |
| [`ffi.ex`](ffi.ex) | Valida a forma de declaração de uma função externa. |

Os valores de `let` ficam disponíveis no corpo. O `if` abaixo retorna `42`.

```exil
(let [n 41] (if (== n 41) (+ n 1) 0))
```
