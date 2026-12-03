# Constantes do compilador

As constantes dão nomes aos valores que mais de uma etapa precisa consultar.

```mermaid
mindmap
  root((Constantes))
    Language
      Formas e nomes reservados
    SourceFiles
      Extensões e raiz
    Limits
      Aridade FFI e expansão
    Bindings
      Vínculo desconhecido
```

## Perguntas frequentes

**Onde altero o vocabulário reservado?**

`Language` reúne palavras do compilador, formas especiais, operadores e os primitivos definidos em `Core.Type`.

**Onde ficam as convenções de arquivo?**

`SourceFiles` contém extensões, o marcador de raiz, o padrão para o nome derivado e os caminhos da biblioteca padrão.

**O que é o vínculo desconhecido?**

É o par de informações `type: :Unknown` e `arity: :unknown` usado quando a expressão ainda não fornece um vínculo mais específico.

## Arquivos

| Arquivo | Módulo | Função |
| --- | --- | --- |
| [`bindings.ex`](bindings.ex) | `Midfield.Constants.Bindings` | Fornece o vínculo padrão de tipo e aridade desconhecidos. |
| [`language.ex`](language.ex) | `Midfield.Constants.Language` | Agrupa o vocabulário que as fases do compilador compartilham. |
| [`limits.ex`](limits.ex) | `Midfield.Constants.Limits` | Fornece o limite de expansão e o intervalo de aridades FFI. |
| [`source_files.ex`](source_files.ex) | `Midfield.Constants.SourceFiles` | Centraliza extensões, raiz e caminhos da biblioteca padrão. |
