# Diagnósticos

O diagnóstico de checagem acrescenta contexto de origem à mensagem de erro.

```mermaid
flowchart LR
  Reason["Motivo do erro"] --> Line["Linha e macro a partir de meta"]
  Line --> File["Prefixo de arquivo a partir do ambiente"]
  File --> Message["Mensagem devolvida à entrada"]
```

## Perguntas frequentes

**De onde vem a linha?**

O código de checagem passa os metadados do nó a `error/2`. O valor padrão para linha ausente é `?` quando há um mapa de metadados.

**Quando aparece o nome de uma macro?**

A mensagem ganha o nome quando a expansão marcou o nó com a chave `:macro`.

**Quem fornece o caminho?**

A checagem de módulo usa `with_file/2` com o ambiente do arquivo.

## Arquivos

| Arquivo | Módulo | Função |
| --- | --- | --- |
| [`diagnostic.ex`](diagnostic.ex) | `Midfield.Diagnostics.Diagnostic` | Acrescenta contexto de arquivo, linha e macro às mensagens. |

## Exemplo

```exil
(fn)
```
