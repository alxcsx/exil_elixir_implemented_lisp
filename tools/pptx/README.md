# Exportar os slides para PowerPoint

Na raiz do repositório, com `uv` e Chromium instalados:

```sh
uv run tools/pptx/export.py slides/index.html -o slides/exil.pptx
```

O `uv` instala as dependências fixadas no cabeçalho de `export.py`. Não precisa de
Node, PowerPoint ou LibreOffice para gerar o arquivo. O Chromium padrão é
`/usr/bin/chromium`; use `--chromium /caminho/para/chromium` para outro executável.
Mantenha as imagens locais acessíveis a partir do HTML.

## O que fica editável

- O Chromium calcula o layout em 1600 × 900; o exportador posiciona caixas de
  texto, fundos, bordas e formas no slide 16:9. Cada linha visual tem sua caixa
  com trechos formatados; o código mantém a fonte monoespaçada, os espaços e as
  quebras do navegador. Instale na máquina de apresentação as fontes usadas pelo
  Chromium de exportação: a substituição de fontes pode deslocar caracteres.
- Círculos, retângulos, linhas, curvas e rótulos SVG viram objetos nativos. As
  fotos e demais imagens raster entram como imagens individuais, não como uma
  captura do slide. Notas de `data-notes` e hiperlinks das fontes são preservados. Cada link fica numa
  forma transparente sobre o texto, que assim mantém a própria cor.
- O destino é o Google Slides: o deck usa Noto Sans e Roboto Mono (Google Fonts),
  que precisam estar instaladas na máquina que exporta. As caixas de texto têm
  folga à direita para evitar quebras. O Google Slides não reproduz o Morph.
- O exportador percorre `Home` → `ArrowRight` → `End` pelo próprio motor do
  HTML, sem uma lista fixa de IDs ou de passos. Cada estado `#slide-passo` vira
  um slide no PPTX. Um clique avança ao próximo estado. O Morph liga etapas
  do mesmo slide e componentes ilustrados compartilhados; outras trocas (ou
  versões sem Morph) usam Fade. Objetos correspondentes têm nomes `!!…`.
- HUD, barra de progresso, gaveta de notas e animações contínuas do CSS não
  entram no PPTX. São exportados os estados estáveis. Não é um conversor HTML
  geral: filtros, máscaras, sombras desfocadas e tipografia SVG complexa não
  são reproduzidos.

## Verificação rápida

```sh
uv run --with python-pptx python -c "from pptx import Presentation as P; p=P('slides/exil.pptx'); assert len(p.slides)>=17; assert all(any(s.has_text_frame for s in sl.shapes) for sl in p.slides)"
```

Ao revisar no PowerPoint, use o modo apresentação para conferir as transições
e o Painel de Seleção para editar os objetos correspondentes.
