# Midfield

As fases intermediárias transformam as formas do parser em módulos prontos para o backend.

```mermaid
flowchart LR
  AST["Formas do parser"] --> Plan["Plano de módulos"]
  Plan --> Macros["Expansão de macros"]
  Macros --> Desugar["Normalização"]
  Desugar --> Check["Checagem"]
  Check --> Result["AST tipada"]
```

## Perguntas frequentes

**Qual fase conhece os arquivos?**

O planejamento identifica os módulos, resolve imports e associa os arquivos ao plano.

**Por que a expansão consulta o verificador?**

Corpos de macro são código Exil. A expansão os verifica antes de executá-los.

**Onde trato a sintaxe de parâmetros variádicos?**

A passagem de normalização remove o separador e registra a posição do parâmetro final.

## Arquivos

| Arquivo | Módulo | Função |
| --- | --- | --- |
| [`modules/`](modules/README.md) | — | Resolve identidade, descoberta e ordem das dependências. |
| [`macros/`](macros/README.md) | — | Registra macros e transforma chamadas em AST expandida. |
| [`desugar/`](desugar/README.md) | — | Normaliza parâmetros variádicos. |
| [`check/`](check/README.md) | — | Resolve tipos, vínculos, chamadas e referências adiantadas. |
| [`constants/`](constants/README.md) | — | Reúne valores compartilhados pelas fases. |
| [`diagnostics/`](diagnostics/README.md) | — | Compõe mensagens com a localização disponível. |
