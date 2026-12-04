// Runs in Chromium, after the deck has rendered the requested step.
() => {
  const slide = document.querySelector('section.slide.active');
  if (!slide) throw new Error('Expected an active section.slide');
  const stage = slide.parentElement.getBoundingClientRect();
  const items = [];
  const shared = new Set();
  const range = document.createRange();
  const canvas = document.createElement('canvas').getContext('2d');
  const styles = new WeakMap();
  const flows = new WeakMap();
  const metrics = new Map();
  const style = (el) => {
    if (!styles.has(el)) styles.set(el, getComputedStyle(el));
    return styles.get(el);
  };
  const px = (value) => parseFloat(value) || 0;
  const rect = (r) => [r.x - stage.x, r.y - stage.y, r.width, r.height];
  const color = (value, opacity) => {
    if (value === 'none' || value === 'transparent' || !opacity) return null;
    const parts = value.match(/^rgba?\(\s*([\d.]+),\s*([\d.]+),\s*([\d.]+)(?:,\s*([\d.]+))?\s*\)$/);
    if (!parts) throw new Error(`Unsupported color: ${value}`);
    const alpha = opacity * Number(parts[4] ?? 1);
    return alpha ? [...parts.slice(1, 4).map(Number), alpha] : null;
  };
  const emit = (key, kind, data) => items.push({ key, kind, ...data });
  const inside = ([x, y, w, h]) => w > 0 && h > 0 && x + w > 0 && y + h > 0 && x < stage.width && y < stage.height;
  const shape = (key, box, fill, radius = 0, stroke = null, width = 0, gradient = null) => {
    if (inside(box) && (fill || stroke || gradient)) emit(key, 'box', { box, fill, radius, stroke, width, gradient });
  };
  const split = (value) => value.match(/(?:\([^)]*\)|[^(),])+/g)?.map(s => s.trim()).filter(Boolean) || [];

  function gradient(style, opacity) {
    const match = /^linear-gradient\((.*)\)$/.exec(style.backgroundImage);
    if (!match) return null;
    const parts = split(match[1]);
    const direction = parts[0];
    const angles = { 'to right': 90, 'to bottom': 180, 'to left': 270, 'to top': 0 };
    const angle = direction.endsWith('deg') ? px(parts.shift()) : direction in angles ? angles[parts.shift()] : 180;
    const stops = parts.map((part, i) => {
      const stop = /^(rgba?\([^)]*\)|transparent)(?:\s+([\d.]+)%)?$/.exec(part);
      if (!stop) throw new Error(`Unsupported gradient stop: ${part}`);
      return [stop[2] === undefined ? (i === 0 ? 0 : i === parts.length - 1 ? 100 : null) : Number(stop[2]),
        color(stop[1], opacity) ?? [0, 0, 0, 0]];
    });
    for (let i = 1; i < stops.length - 1; i++) {
      if (stops[i][0] !== null) continue;
      const start = i - 1;
      let end = i + 1;
      while (stops[end][0] === null) end++;
      for (; i < end; i++) stops[i][0] = stops[start][0] + (stops[end][0] - stops[start][0]) * (i - start) / (end - start);
    }
    // DrawingML interpolates RGB independently of alpha. Match a transparent endpoint to its neighbor.
    stops.forEach((stop, i) => {
      if (stop[1][3] === 0) stop[1] = [...(stops[i - 1]?.[1] || stops[i + 1]?.[1] || stop[1]).slice(0, 3), 0];
    });
    return { angle: (angle + 270) % 360, stops };
  }

  function decorate(key, box, s, opacity) {
    const [x, y, w, h] = box;
    const radius = Math.min(px(s.borderTopLeftRadius), w / 2, h / 2);
    for (const [i, shadow] of split(s.boxShadow).entries()) {
      // A no-blur, zero-offset spread shadow is a second rounded box.
      const match = /^(rgba?\([^)]*\)) 0px 0px 0px ([\d.]+)px$/.exec(shadow);
      if (match) {
        const spread = px(match[2]);
        shape(`${key}:shadow${i}`, [x-spread, y-spread, w+2*spread, h+2*spread], color(match[1], opacity), radius+spread);
      }
    }
    const sides = ['Top', 'Right', 'Bottom', 'Left'];
    const widths = sides.map(side => px(s[`border${side}Width`]));
    const colors = sides.map(side => s[`border${side}Style`] === 'solid' ? color(s[`border${side}Color`], opacity) : null);
    const uniform = colors[0] && widths[0] && widths.every(v => v === widths[0]) && colors.every(c => String(c) === String(colors[0]));
    const grad = gradient(s, opacity);
    shape(`${key}:background`, box, color(s.backgroundColor, opacity), radius, null, 0, grad);
    if (uniform) {
      const b = widths[0];
      shape(`${key}:border`, [x+b/2, y+b/2, w-b, h-b], null, Math.max(0, radius-b/2), colors[0], b);
    } else {
      const [t, r, b, l] = widths;
      [[x,y,w,t],[x+w-r,y,r,h],[x,y+h-b,w,b],[x,y,l,h]].forEach((side, i) => shape(`${key}:border${i}`, side, colors[i]));
    }
    if (s.outlineStyle === 'solid' && px(s.outlineWidth)) {
      const width = px(s.outlineWidth), offset = px(s.outlineOffset) + width/2;
      shape(`${key}:outline`, [x-offset,y-offset,w+2*offset,h+2*offset], null, Math.max(0,radius+offset), color(s.outlineColor,opacity), width);
    }
  }

  function pseudo(el, key, parent, name, opacity) {
    const s = getComputedStyle(el, name);
    if (!['""', "''"].includes(s.content) || s.position !== 'absolute' || s.visibility !== 'visible' || s.display === 'none') return;
    // The padding box of the positioned ancestor is the containing block.
    const host = el.offsetParent && style(el).position === 'static' ? el.offsetParent : el;
    const [x,y,w,h] = host === el ? parent : rect(host.getBoundingClientRect());
    const css = style(host), l = px(css.borderLeftWidth), t = px(css.borderTopWidth);
    const cw = w-l-px(css.borderRightWidth), ch = h-t-px(css.borderBottomWidth);
    const width = s.width === 'auto' ? cw-px(s.left)-px(s.right) : px(s.width);
    const height = s.height === 'auto' ? ch-px(s.top)-px(s.bottom) : px(s.height);
    decorate(`${key}:${name.slice(2)}`, [x+l+(s.left === 'auto' ? cw-px(s.right)-width : px(s.left)),
      y+t+(s.top === 'auto' ? ch-px(s.bottom)-height : px(s.top)), width, height], s, opacity*Number(s.opacity));
  }

  function font(s, ink, scale = 1) {
    const size = px(s.fontSize), family = s.fontFamily, weight = Number(s.fontWeight), italic = s.fontStyle !== 'normal';
    const key = `${s.fontStyle} ${weight} ${size}px ${family}`;
    if (!metrics.has(key)) {
      canvas.font = key;
      const m = canvas.measureText('Exil');
      metrics.set(key, [m.fontBoundingBoxAscent, m.fontBoundingBoxDescent]);
    }
    const [ascent, descent] = metrics.get(key);
    return { family, size: size*scale, weight, italic, ascent: ascent*scale, descent: descent*scale,
      spacing: px(s.letterSpacing)*scale, ink };
  }

  function link(el) {
    const a = el.closest('a[href]');
    return a?.href?.baseVal !== undefined ? new URL(a.href.baseVal, document.baseURI).href : a?.href || null;
  }

  function htmlText(node, owner, ownerKey, opacity, decoration) {
    const el = node.parentElement, s = style(el), text = node.data;
    const paint = font(s, color(s.color, opacity));
    if (!paint.ink || !text || (s.visibility !== 'visible')) return;
    let lines = flows.get(owner);
    if (!lines) flows.set(owner, lines = []);
    const preserve = ['pre', 'pre-wrap', 'break-spaces'].includes(s.whiteSpace);
    const href = link(el);
    const under = decoration?.textDecorationLine.includes('underline') || false;
    const strike = decoration?.textDecorationLine.includes('line-through')
      ? { ink: color(decoration.textDecorationColor, opacity), width: px(decoration.textDecorationThickness) || paint.size/16 } : null;
    const runKey = JSON.stringify([paint, href, under, strike]);
    const transform = s.textTransform;

    function fragment(from, to, value) {
      range.setStart(node, from);
      range.setEnd(node, to);
      const boxes = [...range.getClientRects()].filter(r => r.width > 0 && r.height > 0);
      if (!boxes.length) return;
      if (boxes.length > 1) {
        for (const part of new Intl.Segmenter().segment(text.slice(from, to))) {
          if (part.segment.length < to-from) fragment(from+part.index, from+part.index+part.segment.length, part.segment);
        }
        return;
      }
      const box = rect(boxes[0]);
      if (!inside(box)) return;
      const [x,y,w] = box;
      const baseline = y + paint.ascent;
      if (transform === 'uppercase') value = value.toLocaleUpperCase(document.documentElement.lang || undefined);
      if (transform === 'lowercase') value = value.toLocaleLowerCase(document.documentElement.lang || undefined);
      if (transform === 'capitalize' && (from === 0 || /\s/.test(text[from-1]))) value = value.replace(/^\p{L}/u, c => c.toUpperCase());
      let line = lines.findLast(l => Math.abs(l.baseline - baseline) < 2 && Math.abs(l.right - x) < 1);
      if (!line) {
        line = { key: `${ownerKey}:text${lines.length}`, kind: 'text', x, baseline, right: x, runs: [] };
        lines.push(line);
      } else {
        // Put the line above the backgrounds of all of its inline runs.
        items[line.order] = null;
      }
      const run = line.runs.at(-1);
      if (run?.runKey === runKey) {
        run.text += value;
        run.right = x+w;
      } else line.runs.push({ ...paint, text: value, href, under, strike, x, right: x+w, runKey });
      line.right = x+w;
      line.order = items.push(line)-1;
    }

    if (preserve) {
      for (const m of text.matchAll(/[^\n\t]+|\t/g)) {
        if (m[0] === '\t') continue; // The next Range starts at the browser's tab stop.
        fragment(m.index, m.index+m[0].length, m[0]);
      }
    } else {
      for (const m of text.matchAll(/[^ \t\n\r\f]+|[ \t\n\r\f]+/g)) {
        const value = /^[ \t\n\r\f]/.test(m[0]) ? ' ' : m[0];
        fragment(m.index, m.index+m[0].length, value);
      }
    }
  }

  const local = (el, name) => el[name].baseVal.value;
  const matrix = (m) => [m.a,m.b,m.c,m.d,m.e-stage.x,m.f-stage.y];
  const point = ([a,b,c,d,e,f], x, y) => [a*x+c*y+e,b*x+d*y+f];
  const ellipse = (x,y,rx,ry) => `M${x-rx} ${y} a${rx} ${ry} 0 1 0 ${2*rx} 0 a${rx} ${ry} 0 1 0 ${-2*rx} 0 Z`;
  const rounded = (x,y,w,h,rx,ry) => rx && ry
    ? `M${x+rx} ${y} H${x+w-rx} Q${x+w} ${y} ${x+w} ${y+ry} V${y+h-ry} Q${x+w} ${y+h} ${x+w-rx} ${y+h} H${x+rx} Q${x} ${y+h} ${x} ${y+h-ry} V${y+ry} Q${x} ${y} ${x+rx} ${y} Z`
    : `M${x} ${y} h${w} v${h} h${-w} Z`;

  function geometry(el) {
    switch (el.localName) {
      case 'path': return { d: el.getAttribute('d') || '' };
      case 'line': {
        const [x,y,u,v] = ['x1','y1','x2','y2'].map(a => local(el,a));
        return { line: [x,y,u,v], d: `M${x} ${y} L${u} ${v}` };
      }
      case 'polygon': case 'polyline': {
        const pts = Array.from(el.points, p => `${p.x} ${p.y}`);
        return { d: pts.length ? `M${pts.join(' L')}${el.localName === 'polygon' ? ' Z' : ''}` : '' };
      }
      case 'circle': case 'ellipse': {
        const x = local(el,'cx'), y = local(el,'cy'), rx = local(el,el.localName === 'circle' ? 'r' : 'rx');
        const ry = el.localName === 'circle' ? rx : local(el,'ry');
        return { ellipse: [x-rx,y-ry,2*rx,2*ry], d: rx && ry ? ellipse(x,y,rx,ry) : '' };
      }
      case 'rect': {
        const { x,y,width:w,height:h } = el.getBBox();
        const s = style(el);
        const rx = Math.min(w/2,px(s.rx === 'auto' ? s.ry : s.rx));
        const ry = Math.min(h/2,px(s.ry === 'auto' ? s.rx : s.ry));
        return { box: [x,y,w,h], radii: [rx,ry], d: w && h ? rounded(x,y,w,h,rx,ry) : '' };
      }
      default: return null;
    }
  }

  function clip(s, el) {
    const id = /#([^"')]+)["']?\)$/.exec(s.clipPath)?.[1];
    if (!id) return null;
    const node = document.getElementById(id);
    if (!node || node.localName !== 'clipPath') throw new Error(`Missing SVG clip: ${id}`);
    const prefix = node.clipPathUnits.baseVal === 2
      ? (() => { const {x,y,width,height} = el.getBBox(); return new DOMMatrix([width,0,0,height,x,y]); })()
      : new DOMMatrix();
    function transform(m, child) {
      const list = child.transform?.baseVal;
      for (let i = 0; i < (list?.numberOfItems || 0); i++) m = m.multiply(list.getItem(i).matrix);
      return m;
    }
    function paths(parent, m) {
      return [...parent.children].flatMap(child => {
        const next = transform(m, child), g = geometry(child);
        return g?.d ? [{ d: g.d, matrix: [next.a,next.b,next.c,next.d,next.e,next.f], rule: style(child).clipRule }]
          : paths(child, next);
      });
    }
    return paths(node, transform(prefix, node));
  }

  function svg(el, key, s, opacity) {
    const ctm = el.getScreenCTM?.();
    if (!ctm) return;
    const m = matrix(ctm), scale = Math.hypot(m[0],m[1]), scaleY = Math.hypot(m[2],m[3]);
    if (!scale || !scaleY) return;
    if (el.localName === 'text') {
      const text = el.textContent.replace(/[\t\n\r ]+/g, ' ').trim();
      if (!text || !el.getNumberOfChars()) return;
      const paint = font(s, color(s.fill, opacity*Number(s.fillOpacity)), scaleY);
      if (!paint.ink) return;
      const start = el.getStartPositionOfChar(0), [x,baseline] = point(m,start.x,start.y);
      const right = x + el.getComputedTextLength()*scale;
      emit(`${key}:text`, 'text', { x, baseline, right, rotation: Math.atan2(m[1],m[0])*180/Math.PI,
        runs: [{ ...paint, text, href: link(el), x, right }] });
      return;
    }
    const g = geometry(el);
    if (!g?.d) return;
    const fill = el.localName === 'line' ? null : color(s.fill,opacity*Number(s.fillOpacity));
    const stroke = color(s.stroke,opacity*Number(s.strokeOpacity));
    if (!fill && !stroke) return;
    const k = s.vectorEffect === 'non-scaling-stroke' ? 1 : Math.sqrt(scale*scaleY);
    emit(key, 'svg', { ...g, matrix: m, fill, stroke, width: px(s.strokeWidth)*k, rule: s.fillRule,
      dash: s.strokeDasharray === 'none' ? [] : (s.strokeDasharray.match(/[\d.]+/g) || []).map(v => Number(v)*k),
      cap: s.strokeLinecap, join: s.strokeLinejoin, miter: px(s.strokeMiterlimit),
      offset: px(s.strokeDashoffset)*k, clip: clip(s,el) });
  }

  function walk(el, key, inheritedOpacity, flow, flowKey, decor) {
    const s = style(el), opacity = inheritedOpacity*Number(s.opacity);
    if (s.display === 'none' || s.contentVisibility === 'hidden' || !opacity) return;
    if (el instanceof SVGElement) {
      if (['defs','clipPath','mask','pattern','symbol','marker','title','desc','style'].includes(el.localName)) return;
      if (s.visibility === 'visible') svg(el,key,s,opacity);
      if (el.localName !== 'text') [...el.children].forEach((child,i) => walk(child,child.id || `${key}.${i}`,opacity,flow,flowKey,decor));
      return;
    }
    if (['SCRIPT','STYLE','TEMPLATE'].includes(el.tagName)) return;
    const component = window.__pptxComponents.get(el);
    if (component) { key = component; shared.add(key); }
    if (el === slide || !['inline','contents'].includes(s.display)) { flow = el; flowKey = key; }
    if (s.textDecorationLine !== 'none') decor = s;
    const visible = s.visibility === 'visible';
    if (visible && s.display !== 'contents') {
      const boxes = [...el.getClientRects()].map(rect);
      boxes.forEach((box,i) => decorate(i ? `${key}:fragment${i}` : key, box, s, opacity));
      if (el instanceof HTMLImageElement && boxes[0] && inside(boxes[0])) {
        if (!el.naturalWidth) throw new Error(`Image did not load: ${el.currentSrc || el.src}`);
        const css = ['Left','Top','Right','Bottom'].map(side => px(s[`border${side}Width`])+px(s[`padding${side}`]));
        const [x,y,w,h] = boxes[0], [l,t,r,b] = css;
        emit(`${key}:image`, 'image', { box: [x+l,y+t,w-l-r,h-t-b], src: el.currentSrc || el.src,
          natural: [el.naturalWidth,el.naturalHeight], fit: s.objectFit, position: s.objectPosition,
          radius: px(s.borderTopLeftRadius), opacity, alt: el.alt, href: link(el) });
      }
      if (boxes[0]) pseudo(el,key,boxes[0],'::before',opacity);
    }
    let i = 0;
    for (const child of el.childNodes) {
      if (child.nodeType === Node.ELEMENT_NODE) walk(child,child.id || `${key}.${i++}`,opacity,flow,flowKey,decor);
      else if (child.nodeType === Node.TEXT_NODE) htmlText(child,flow,flowKey,opacity,decor);
    }
    if (visible && s.display !== 'contents') pseudo(el,key,rect(el.getBoundingClientRect()),'::after',opacity);
  }

  walk(slide, slide.id, 1);
  return { id: slide.id, size: [stage.width,stage.height], notes: slide.dataset.notes || '', shared: [...shared],
    background: color(style(slide.parentElement).backgroundColor,1), items: items.filter(Boolean) };
}
