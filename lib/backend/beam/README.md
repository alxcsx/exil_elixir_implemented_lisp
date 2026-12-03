# Carregamento na BEAM

O carregador instala o bytecode compilado na VM sob o nome que o backend escolheu.

```mermaid
flowchart TD
  Input["Nome do módulo e binário BEAM"] --> Load[":code.load_binary"]
  Load -->|"Módulo carregado"| OK[":ok"]
  Load -->|"Falha de carregamento"| Error["{:error, reason}"]
```

## Perguntas frequentes

**Quem chama o carregador?**

`Backend.Compiler` chama o carregador depois que `:compile.forms` gera o bytecode.

**Preciso gravar um arquivo?**

`load_bytecode/2` entrega o binário diretamente a `:code.load_binary`, com o nome de origem `nofile`.

**Onde começa a execução?**

O compilador chama a função de inicialização depois que o carregamento termina.

## Arquivos

| Arquivo | Módulo | Função |
| --- | --- | --- |
| [`loader.ex`](loader.ex) | `Backend.Beam.Loader` | Carrega o binário compilado na VM com `:code.load_binary`. |
