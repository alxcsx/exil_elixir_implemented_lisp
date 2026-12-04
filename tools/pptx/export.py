#!/usr/bin/env python3
# /// script
# requires-python = ">=3.11"
# dependencies = [
#   "fonttools==4.60.1",
#   "lxml==6.0.2",
#   "pillow==12.2.0",
#   "playwright==1.56.0",
#   "python-pptx==1.0.2",
#   "skia-pathops==0.9.1",
# ]
# ///
"""Convert a local HTML deck to editable DrawingML, one slide per browser state."""

import argparse
from hashlib import sha256
from io import BytesIO
from pathlib import Path
import re
from urllib.parse import unquote, urlsplit
from urllib.request import urlopen

from fontTools.misc.transform import Transform
from fontTools.pens.basePen import decomposeQuadraticSegment
from fontTools.pens.recordingPen import RecordingPen
from fontTools.pens.transformPen import TransformPen
from fontTools.svgLib.path import parse_path
from lxml import etree
import pathops
from PIL import Image
from playwright.sync_api import sync_playwright
from pptx import Presentation
from pptx.enum.shapes import MSO_CONNECTOR, MSO_SHAPE
from pptx.enum.text import MSO_ANCHOR, MSO_AUTO_SIZE
from pptx.oxml.ns import qn
from pptx.util import Emu


VIEWPORT = {"width": 1600, "height": 900}
EMU_PER_PX = 7620  # 1600 × 900 px → 13⅓ × 7½ in
STATE = re.compile(r"#(\d+)-(\d+)\Z")
MC = "http://schemas.openxmlformats.org/markup-compatibility/2006"
MORPH = "http://schemas.microsoft.com/office/powerpoint/2015/09/main"
CAPTURE = Path(__file__).with_name("capture.js").read_text(encoding="utf-8")

# Identical illustrated components may be reused on different logical slides
# (e.g. a brand). A component repeated within one slide is not unambiguous.
COMPONENTS = r"""() => {
  const occurrences = new Map();
  for (const section of document.querySelectorAll('section.slide')) {
    for (const el of section.querySelectorAll('[class]')) {
      if (el instanceof SVGElement || !el.querySelector('svg') || !el.textContent.trim() || el.id || el.querySelector('[id]')) continue;
      const signature = el.outerHTML.replace(/>\s*\n\s*</g, '> <');
      const group = occurrences.get(signature) || [];
      group.push([section, el]);
      occurrences.set(signature, group);
    }
  }
  window.__pptxComponents = new WeakMap();
  let i = 0;
  for (const group of occurrences.values()) {
    if (group.length < 2 || new Set(group.map(([section]) => section)).size !== group.length) continue;
    const name = `@shared${i++}`;
    group.forEach(([, el]) => window.__pptxComponents.set(el, name));
  }
}"""


def emu(px):
    return Emu(round(px * EMU_PER_PX))


def add(parent, tag, **attrs):
    return etree.SubElement(parent, qn(tag), {k: str(v) for k, v in attrs.items()})


def srgb(parent, color):
    rgb = add(parent, "a:srgbClr", val="".join(f"{round(v):02X}" for v in color[:3]))
    if color[3] < 1:
        add(rgb, "a:alpha", val=round(color[3] * 100000))
    return rgb


def fill(parent, color=None, gradient=None):
    if gradient:
        grad = add(parent, "a:gradFill", rotWithShape=1)
        stops = add(grad, "a:gsLst")
        for position, ink in gradient["stops"]:
            srgb(add(stops, "a:gs", pos=round(position * 1000)), ink)
        add(grad, "a:lin", ang=round(gradient["angle"] * 60000), scaled=0)
    elif color:
        srgb(add(parent, "a:solidFill"), color)
    else:
        add(parent, "a:noFill")


def stroke(parent, color, width, dash=(), cap="butt", join="miter"):
    line = add(parent, "a:ln", w=emu(width), cap={"round": "rnd", "square": "sq"}.get(cap, "flat"))
    fill(line, color if width > 0 else None)
    if color and width > 0:
        if dash and any(dash):
            if len(dash) % 2:
                dash = dash * 2
            pattern = add(line, "a:custDash")
            for length, gap in zip(dash[::2], dash[1::2]):
                add(pattern, "a:ds", d=max(1, round(length / width * 100000)), sp=max(1, round(gap / width * 100000)))
        add(line, {"round": "a:round", "bevel": "a:bevel"}.get(join, "a:miter"))
    return line


def box_shape(shapes, box, radius=0, ellipse=False):
    kind = MSO_SHAPE.OVAL if ellipse else MSO_SHAPE.ROUNDED_RECTANGLE if radius else MSO_SHAPE.RECTANGLE
    shape = shapes.add_shape(kind, *map(emu, box))
    if radius:
        shape.adjustments[0] = min(0.5, radius / min(box[2:]))
    return shape


def line_shape(shapes, coords, ink, width, **attrs):
    shape = shapes.add_connector(MSO_CONNECTOR.STRAIGHT, *map(emu, coords))
    stroke(shape._element.spPr, ink, width, **attrs)
    return shape


def path_record(d, matrix):
    pen = RecordingPen()
    parse_path(d, TransformPen(pen, matrix))
    return pen


def skia_path(d, matrix, rule):
    path = pathops.Path()
    path.fillType = pathops.FillType.EVEN_ODD if rule == "evenodd" else pathops.FillType.WINDING
    path_record(d, matrix).replay(path.getPen())
    return path


def custom_shape(shapes, recording):
    ops = []
    for op, points in recording.value:
        if op == "qCurveTo":
            ops.extend((op, pair) for pair in decomposeQuadraticSegment(points))
        elif op != "endPath":
            ops.append((op, points))
    if not any(op in ("lineTo", "qCurveTo", "curveTo") for op, _ in ops):
        return None
    xs, ys = zip(*(pt for _, pts in ops for pt in pts))
    x, y = min(xs), min(ys)
    w, h = max(1 / EMU_PER_PX, max(xs) - x), max(1 / EMU_PER_PX, max(ys) - y)
    shape = box_shape(shapes, (x, y, w, h))
    props = shape._element.spPr
    props.remove(props.find(qn("a:prstGeom")))
    geom = add(props, "a:custGeom")
    for child in ("avLst", "gdLst", "ahLst", "cxnLst"):
        add(geom, "a:" + child)
    add(geom, "a:rect", l="l", t="t", r="r", b="b")
    path = add(add(geom, "a:pathLst"), "a:path", w=emu(w), h=emu(h), extrusionOk=0)
    tags = {"moveTo": "moveTo", "lineTo": "lnTo", "qCurveTo": "quadBezTo", "curveTo": "cubicBezTo", "closePath": "close"}
    for op, points in ops:
        cmd = add(path, f"a:{tags[op]}")
        for u, v in points:
            add(cmd, "a:pt", x=emu(u - x), y=emu(v - y))
    return shape


def clipped_svg(shapes, item):
    matrix = Transform(*item["matrix"])
    clip = None
    for entry in item["clip"]:
        child = skia_path(entry["d"], matrix.transform(entry["matrix"]), entry["rule"])
        clip = child if clip is None else pathops.op(clip, child, pathops.PathOp.UNION)
    if clip is None:
        return None
    path = skia_path(item["d"], matrix, item["rule"])

    def clipped_shape(ink):
        result = pathops.op(path, clip, pathops.PathOp.INTERSECTION)
        result.convertConicsToQuads()
        recording = RecordingPen()
        result.draw(recording)
        shape = custom_shape(shapes, recording)
        if shape is not None:
            fill(shape._element.spPr, ink)
            stroke(shape._element.spPr, None, 0)
        return shape

    # Clip the stroke outline separately: outlining a clipped fill would
    # incorrectly draw a new line along the boundary of the clipping region.
    body = clipped_shape(item["fill"]) if item["fill"] else None
    if item["stroke"] and item["width"]:
        cap = getattr(pathops.LineCap, f"{item['cap'].upper()}_CAP")
        join = getattr(pathops.LineJoin, f"{item['join'].upper()}_JOIN", pathops.LineJoin.MITER_JOIN)
        dash = item["dash"]
        path.stroke(item["width"], cap, join, item["miter"], dash * (1 + len(dash) % 2), item["offset"])
        path.convertConicsToQuads()
        edge = clipped_shape(item["stroke"])
        if edge is not None:
            edge.name = f"!!{item['key']}:clippedStroke"
    return body


def draw_svg(shapes, item):
    a, b, c, d, tx, ty = item["matrix"]
    attrs = {k: item[k] for k in ("dash", "cap", "join")}
    ink, outline, width = item["fill"], item["stroke"], item["width"]
    if item["clip"] is not None:
        return clipped_svg(shapes, item)
    if "line" in item:
        x, y, u, v = item["line"]
        return line_shape(shapes, (a*x+c*y+tx, b*x+d*y+ty, a*u+c*v+tx, b*u+d*v+ty), outline, width, **attrs)
    else:
        native = item.get("ellipse") or item.get("box")
        rx, ry = item.get("radii", (0, 0))
        if native and abs(b) < 1e-9 and abs(c) < 1e-9 and a > 0 and d > 0 and abs(rx*a - ry*d) < 1e-6:
            x, y, w, h = native
            shape = box_shape(shapes, (a*x+tx, d*y+ty, a*w, d*h), rx*a, "ellipse" in item)
        else:
            if item["rule"] == "evenodd" and ink:
                recording = RecordingPen()
                pathops.simplify(skia_path(item["d"], item["matrix"], item["rule"])).draw(recording)
            else:
                recording = path_record(item["d"], item["matrix"])
            shape = custom_shape(shapes, recording)
    if shape is not None:
        fill(shape._element.spPr, ink)
        stroke(shape._element.spPr, outline, width, **attrs)
    return shape


def draw_text(shapes, item, fonts):
    runs = item["runs"]
    ascent = max(r["ascent"] for r in runs)
    descent = max(r["descent"] for r in runs)
    x, y = item["x"], item["baseline"] - ascent
    # The browser already chose the line breaks. Leave a small edit gutter;
    # never let Office rewrap or shrink a line/caption/code fragment.
    shape = shapes.add_textbox(emu(x), emu(y), emu((item["right"] - x) * 1.04 + 12), emu(ascent + descent + 2))
    rotation = item.get("rotation", 0)
    if rotation:
        shape.rotation = rotation % 360
    text = shape.text_frame
    text.margin_top = text.margin_bottom = text.margin_left = text.margin_right = 0
    text.vertical_anchor = MSO_ANCHOR.TOP
    text.word_wrap = False
    text.auto_size = MSO_AUTO_SIZE.NONE
    p = text.paragraphs[0]
    p.space_before = p.space_after = 0
    for i, data in enumerate(runs):
        r = p.add_run()
        r.text = data["text"]
        props = r._r.get_or_add_rPr()
        props.set("sz", str(max(100, round(data["size"] * EMU_PER_PX / 127))))
        props.set("b", "1" if data["weight"] >= 600 else "0")
        props.set("i", "1" if data["italic"] else "0")
        props.set("u", "sng" if data.get("under") else "none")
        props.set("spc", str(round(data["spacing"] * EMU_PER_PX / 127)))
        fill(props, data["ink"])
        typeface = fonts[data["family"]]
        for tag in ("latin", "ea", "cs"):
            add(props, f"a:{tag}", typeface=typeface)
        if data["text"] != data["text"].strip():
            r._r.find(qn("a:t")).set("{http://www.w3.org/XML/1998/namespace}space", "preserve")
        if data.get("strike") and data["strike"]["ink"]:
            strike = data["strike"]
            yy = item["baseline"] - data["size"] * 0.29
            mark = line_shape(shapes, (data["x"], yy, data["right"], yy), strike["ink"], strike["width"])
            mark.name = f"!!{item['key']}:strike{i}"
        if data["href"]:
            # A text hyperlink takes the theme's blue in Office and Google Slides.
            # Link a transparent shape over the run so the text keeps its color.
            hit = box_shape(shapes, (data["x"], y, data["right"] - data["x"], ascent + descent))
            fill(hit._element.spPr)
            stroke(hit._element.spPr, None, 0)
            hit.click_action.hyperlink.address = data["href"]
            hit.name = f"!!{item['key']}:link{i}"
    return shape


def image_position(value, extra):
    if value.endswith("%"):
        return float(value[:-1]) / 100 * extra
    if value.endswith("px"):
        return float(value[:-2])
    raise ValueError(f"Unsupported image position: {value}")


class Images:
    def __init__(self, request):
        self.request = request
        self.cache = {}

    def get(self, src):
        if src not in self.cache:
            url = urlsplit(src)
            if url.scheme == "file":
                data = Path(unquote(url.path)).read_bytes()
            elif url.scheme == "data":
                with urlopen(src) as response:
                    data = response.read()
            elif url.scheme in ("http", "https"):
                response = self.request.get(src, fail_on_status_code=True)
                data = response.body()
                response.dispose()
            else:
                raise ValueError(f"Unsupported image source: {src}")
            # Keep original photos/images byte-for-byte when Office supports them.
            # Decode other raster formats (e.g. WebP) without rasterizing the slide.
            with Image.open(BytesIO(data)) as image:
                if image.format not in {"BMP", "GIF", "JPEG", "PNG", "TIFF"}:
                    out = BytesIO()
                    image.convert("RGBA").save(out, format="PNG")
                    data = out.getvalue()
            self.cache[src] = data
        return self.cache[src]

    def draw(self, shapes, item):
        x, y, w, h = item["box"]
        iw, ih = item["natural"]
        fit = item["fit"]
        if fit != "fill":
            scale = (max if fit == "cover" else min)(w/iw, h/ih)
            if fit == "none":
                scale = 1
            elif fit == "scale-down":
                scale = min(1, scale)
            dw, dh = iw*scale, ih*scale
            pos_x, pos_y = item["position"].split()
            left = image_position(pos_x, w-dw)
            top = image_position(pos_y, h-dh)
            right, bottom = min(w, left+dw), min(h, top+dh)
            crop = [max(0, -left)/dw, max(0, -top)/dh, max(0, left+dw-w)/dw, max(0, top+dh-h)/dh]
            x, y, w, h = x+max(0, left), y+max(0, top), right-max(0, left), bottom-max(0, top)
        else:
            crop = [0, 0, 0, 0]
        if w <= 0 or h <= 0:
            return None
        picture = shapes.add_picture(BytesIO(self.get(item["src"])), *map(emu, (x, y, w, h)))
        picture.crop_left, picture.crop_top, picture.crop_right, picture.crop_bottom = crop
        props = picture._element.spPr
        if item["radius"]:
            geom = props.find(qn("a:prstGeom"))
            geom.set("prst", "roundRect")
            add(geom.find(qn("a:avLst")), "a:gd", name="adj", fmla=f"val {min(50000, round(item['radius']/min(w,h)*100000))}")
        if item["opacity"] < 1:
            add(picture._element.blipFill.blip, "a:alphaModFix", amt=round(item["opacity"] * 100000))
        picture._element.nvPicPr.cNvPr.set("descr", item["alt"])
        if item["href"]:
            picture.click_action.hyperlink.address = item["href"]
        return picture


def transition(slide, morph):
    el = slide._element
    fade = etree.Element(qn("p:transition"), spd="fast", advClick="1")
    add(fade, "p:fade")
    if not morph:
        el.append(fade)
        return
    alt = etree.SubElement(el, f"{{{MC}}}AlternateContent", nsmap={"mc": MC, "p159": MORPH})
    choice = etree.SubElement(alt, f"{{{MC}}}Choice", Requires="p159")
    etree.SubElement(add(choice, "p:transition", spd="med", advClick=1), f"{{{MORPH}}}morph", option="byObject")
    etree.SubElement(alt, f"{{{MC}}}Fallback").append(fade)


def draw_slide(deck, frame, fonts, images, morph=None):
    slide = deck.slides.add_slide(deck.slide_layouts[6])
    slide._element.cSld.set("name", frame["name"])
    background = slide.background.fill
    background.solid()
    solid = slide._element.cSld.bg.bgPr.find(qn("a:solidFill"))
    srgb(solid, frame["background"] or [255, 255, 255, 1])
    if frame["notes"]:
        slide.notes_slide.notes_text_frame.text = frame["notes"]
    names = set()
    shapes = slide.shapes
    for item in frame["items"]:
        kind = item["kind"]
        key = item["key"]
        if key in names:
            raise ValueError(f"Duplicate shape key: {key}")
        names.add(key)
        if kind == "box":
            shape = box_shape(shapes, item["box"], item["radius"])
            fill(shape._element.spPr, item["fill"], item["gradient"])
            stroke(shape._element.spPr, item["stroke"], item["width"])
        elif kind == "svg":
            shape = draw_svg(shapes, item)
        elif kind == "text":
            shape = draw_text(shapes, item, fonts)
        elif kind == "image":
            shape = images.draw(shapes, item)
        else:
            raise ValueError(f"Unknown layout item: {kind}")
        if shape is not None:
            shape.name = "!!" + (key if len(key) <= 120 else sha256(key.encode()).hexdigest())
    if morph is not None:
        transition(slide, morph)


def state(page):
    if not (match := STATE.fullmatch("#" + urlsplit(page.url).fragment)):
        raise ValueError(f"Expected deck navigation to set #<slide>-<step>: {page.url}")
    return tuple(map(int, match.groups()))


def font_resolver(page):
    session = page.context.new_cdp_session(page)
    session.send("DOM.enable")
    session.send("CSS.enable")
    fonts = {}

    def resolve(items):
        needed = dict.fromkeys(run["family"] for item in items if item["kind"] == "text" for run in item["runs"])
        missing = [family for family in needed if family not in fonts]
        if not missing:
            return fonts
        page.evaluate("""families => {
          const root = document.createElement('div');
          root.id = '__pptx_font_probe';
          root.style.cssText = 'position:fixed; left:0; top:0; z-index:2147483647;';
          families.forEach((family, i) => {
            const probe = document.createElement('div');
            probe.id = `__pptx_font_${i}`;
            probe.style.font = `20px ${family}`;
            probe.textContent = 'Exil 123';
            root.append(probe);
          });
          document.body.append(root);
          return document.fonts.ready.then(() => new Promise(resolve =>
            requestAnimationFrame(() => requestAnimationFrame(() => resolve()))));
        }""", missing)
        root = session.send("DOM.getDocument")["root"]["nodeId"]
        for i, family in enumerate(missing):
            node = session.send("DOM.querySelector", {"nodeId": root, "selector": f"#__pptx_font_{i}"})["nodeId"]
            used = session.send("CSS.getPlatformFontsForNode", {"nodeId": node})["fonts"]
            if not used:
                raise ValueError(f"Chromium did not resolve a font for {family}")
            fonts[family] = max(used, key=lambda font: font["glyphCount"])["familyName"]
        page.evaluate("document.getElementById('__pptx_font_probe').remove()")
        return fonts

    return resolve


def export(source, output, chromium):
    deck = Presentation()
    deck.slide_width, deck.slide_height = map(emu, VIEWPORT.values())
    logical = 0
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=chromium)
        page = browser.new_page(viewport=VIEWPORT, device_scale_factor=1, reduced_motion="reduce")
        page.goto(source.resolve().as_uri() + "#1-0", wait_until="load")
        page.add_style_tag(content="*, *::before, *::after { transition: none !important; animation: none !important; }")
        page.evaluate("document.fonts.ready.then(() => true)")
        page.keyboard.press("End")
        last = state(page)
        page.keyboard.press("Home")
        prev = None
        current = state(page)
        if current != (1, 0):
            raise ValueError(f"Home did not navigate to the first slide: {current}")
        page.evaluate(COMPONENTS)
        fonts = font_resolver(page)
        images = Images(page.context.request)
        while True:
            number, step = current
            if not prev or number != prev[0]:
                logical += 1
            frame = page.evaluate(CAPTURE)
            if frame["size"] != list(VIEWPORT.values()):
                raise ValueError(f"Expected a 16:9 stage filling the viewport, got {frame['size']}")
            frame["name"] = f"#{number}-{step} · {frame['id']}"
            shared = set(frame["shared"])
            morph = None if prev is None else number == prev[0] or bool(shared & prev[1])
            draw_slide(deck, frame, fonts(frame["items"]), images, morph)
            if current == last:
                break
            prev = number, shared
            page.keyboard.press("ArrowRight")
            current = state(page)
            if current not in ((number, step + 1), (number + 1, 0)) or current > last:
                raise ValueError(f"Unexpected deck navigation: #{number}-{step} → {current}; expected ending {last}")
        browser.close()
    output.parent.mkdir(parents=True, exist_ok=True)
    deck.save(output)
    print(f"{output}: {len(deck.slides)} slides PPTX, {logical} slides HTML")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="HTML deck")
    parser.add_argument("-o", "--output", type=Path, required=True, help="editable PPTX")
    parser.add_argument("--chromium", default="/usr/bin/chromium", help="Chromium executable")
    args = parser.parse_args()
    if not args.source.is_file():
        parser.error(f"HTML file not found: {args.source}")
    if args.output.suffix.lower() != ".pptx" or args.source.resolve() == args.output.resolve():
        parser.error("Output must be a separate .pptx file")
    export(args.source, args.output, args.chromium)


if __name__ == "__main__":
    main()
