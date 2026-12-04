# Exemplos

Cada arquivo desta pasta é um programa Exil. Os exemplos na raiz de `samples/` executam com sucesso; os de [`errors/`](errors/) devem ser rejeitados. As seções seguem uma ordem de leitura em que cada grupo usa os recursos apresentados antes.

```mermaid
timeline
    title Ordem de leitura
    Fundamentos : valores : estruturas de dados : funções : recursão
    Tipos : assinaturas e genéricos : estreitamento : tipos recursivos e sobrecarga
    Organização e extensão : módulos : macros
    Integração : FFI : erros esperados
```

## Como executar

Gere o executável na raiz do projeto e informe o caminho do exemplo:

```bash
mix escript.build
./exil samples/basics.exl
```

## Fundamentos

| Arquivo | Conteúdo |
| --- | --- |
| [`basics.exl`](basics.exl) | Tipos primitivos e operações básicas. |
| [`data_structures.exl`](data_structures.exl) | Listas, tuplas e mapas tipados. |
| [`functions.exl`](functions.exl) | Funções, closures e escopo. |
| [`higher_order.exl`](higher_order.exl) | Função recebida como argumento, com assinatura explícita. |
| [`recursion.exl`](recursion.exl) | Algoritmos recursivos com `spec`. |

## Sistema de tipos

| Arquivo | Conteúdo |
| --- | --- |
| [`types.exl`](types.exl) | Aliases, `spec`, tipos genéricos e subtipagem. |
| [`generics.exl`](generics.exl) | `forall`, limites de tipo e inferência sobre listas. |
| [`narrowing.exl`](narrowing.exl) | Estreitamento com `is?`, `assert` e `switch`. |
| [`unknown_narrowing.exl`](unknown_narrowing.exl) | Estreitamento de valores `Unknown`. |
| [`never_and_recursion.exl`](never_and_recursion.exl) | `Never`, `panic` e inferência do retorno recursivo. |
| [`recursive_types.exl`](recursive_types.exl) | Tipos recursivos e desestruturação após o teste de tipo. |
| [`overload.exl`](overload.exl) | Sobrecarga com `def-overload` e com `&`. |

Consulte o [verificador de tipos](../lib/midfield/check/README.md) para as regras aplicadas.

## Módulos

| Arquivo | Conteúdo |
| --- | --- |
| [`modules.exl`](modules.exl) | Declaração e importação de módulos. |
| [`parity.exl`](parity.exl) | Recursão mútua tipada em um programa com módulos. |

## Macros

| Arquivo | Conteúdo |
| --- | --- |
| [`macros.exl`](macros.exl) | Definição de macros com `quote` e `unquote`. |
| [`type_macros.exl`](type_macros.exl) | Macros que geram a sintaxe de `def-type` e `spec`. |
| [`macro_errors.exl`](macro_errors.exl) | Verificação do código gerado, com a linha da chamada. |
| [`macro_inspection.exl`](macro_inspection.exl) | Entrada para `--expand`, `--expand-1` e `--expand --typed`. |

O processo de expansão está descrito em [macros](../lib/midfield/macros/README.md).

## FFI

| Arquivo | Conteúdo |
| --- | --- |
| [`ffi.exl`](ffi.exl) | Chamadas a funções de Elixir e Erlang. |
| [`safe_ffi.exl`](safe_ffi.exl) | Verificação da fronteira definida por `spec`. |
| [`ffi_in_macro.exl`](ffi_in_macro.exl) | Chamadas externas durante a expansão, incluindo `_unsafe_ffi`. |

## Erros esperados

Executar um destes arquivos produz uma mensagem `Compiler Error`.

### Nomes, chamadas e módulos

| Arquivo | Motivo da rejeição |
| --- | --- |
| [`unbound_identifier.exl`](errors/unbound_identifier.exl) | Identificador não declarado. |
| [`forward_function_before_definition.exl`](errors/forward_function_before_definition.exl) | Chamada que depende de uma função ainda não definida. |
| [`circular_dependency.exl`](errors/circular_dependency.exl) | Dependência circular entre módulos. |
| [`arity_mismatch.exl`](errors/arity_mismatch.exl) | Número incorreto de argumentos. |
| [`calling_non_function.exl`](errors/calling_non_function.exl) | Chamada de um valor `Int`. |
| [`calling_unknown.exl`](errors/calling_unknown.exl) | Chamada de `Unknown` sem estreitamento. |

### Incompatibilidade de tipos

| Arquivo | Motivo da rejeição |
| --- | --- |
| [`wrong_argument_type.exl`](errors/wrong_argument_type.exl) | Tipo de argumento incompatível. |
| [`wrong_return_type.exl`](errors/wrong_return_type.exl) | Retorno diferente do declarado na `spec`. |
| [`structural_type_mismatch.exl`](errors/structural_type_mismatch.exl) | Mapa sem um campo obrigatório. |
| [`union_type_mismatch.exl`](errors/union_type_mismatch.exl) | Valor fora da união declarada. |
| [`generic_constraint_error.exl`](errors/generic_constraint_error.exl) | Argumentos incompatíveis com a mesma variável de tipo. |
| [`conflicting_parameter.exl`](errors/conflicting_parameter.exl) | Chamadas incompatíveis de um parâmetro funcional. |
| [`unknown_without_narrowing.exl`](errors/unknown_without_narrowing.exl) | Uso de `Unknown` como `Int` sem estreitamento. |
| [`is_untestable_type.exl`](errors/is_untestable_type.exl) | Tipo que `is?` não consegue testar. |
| [`incomplete_switch.exl`](errors/incomplete_switch.exl) | `switch` sem um caso para `Str`. |
| [`never_absurd.exl`](errors/never_absurd.exl) | `absurd` recebe um tipo diferente de `Never`. |
| [`overload_arity.exl`](errors/overload_arity.exl) | Ramos de `def-overload` com aridades diferentes. |

### Casos de regressão da inferência

| Arquivo | Motivo da rejeição |
| --- | --- |
| [`audit_equivalent_union.exl`](errors/audit_equivalent_union.exl) | Interseção de mapas usada onde se espera `Int`. |
| [`audit_function_union.exl`](errors/audit_function_union.exl) | Argumento incompatível com os membros de uma união de funções. |
| [`audit_non_callable_union.exl`](errors/audit_non_callable_union.exl) | Chamada de uma união de `Int` e `Str`. |
| [`audit_generic_bound.exl`](errors/audit_generic_bound.exl) | Lista de `Str` contra um limite `Int` inferido. |
| [`audit_parameter.exl`](errors/audit_parameter.exl) | Exigências incompatíveis sobre o mesmo parâmetro. |
| [`audit_recursion.exl`](errors/audit_recursion.exl) | Retorno recursivo incompatível. |
| [`audit_rigid_variable.exl`](errors/audit_rigid_variable.exl) | Chamada de uma variável de `forall` sem limite de função. |
| [`audit_nested_rigid_variable.exl`](errors/audit_nested_rigid_variable.exl) | O mesmo caso com a variável em uma estrutura aninhada. |

### Macros e FFI

| Arquivo | Motivo da rejeição |
| --- | --- |
| [`macro_error.exl`](errors/macro_error.exl) | `panic` durante a expansão. |
| [`ffi_unknown_without_narrowing.exl`](errors/ffi_unknown_without_narrowing.exl) | Resultado de `_ffi` sem `spec` usado em uma soma. |
| [`ffi_unknown_in_macro.exl`](errors/ffi_unknown_in_macro.exl) | O mesmo erro dentro de uma macro. |
| [`unsafe_ffi_without_type.exl`](errors/unsafe_ffi_without_type.exl) | `_ffi` não verificada, sem `spec`, produz `Unknown`. |
| [`ffi_boundary.exl`](errors/ffi_boundary.exl) | Falha de fronteira em execução. |
| [`ffi_boundary_in_macro.exl`](errors/ffi_boundary_in_macro.exl) | Falha de fronteira durante a expansão. |
| [`ffi_nested_function.exl`](errors/ffi_nested_function.exl) | Falha de fronteira em uma função retornada pela FFI. |
