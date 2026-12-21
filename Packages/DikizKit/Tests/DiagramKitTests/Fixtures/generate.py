#!/usr/bin/env python3 -I
"""Writes the synthetic DiagramKit fixtures (run from this folder: python3 -I generate.py).
Everything here is invented test data: no real diagrams, no secrets."""
import base64, gzip, io, json, struct, urllib.parse, zipfile, zlib, os

here = os.path.dirname(os.path.abspath(__file__))
def out(name, data, mode="w"):
    with open(os.path.join(here, name), mode) as f:
        f.write(data)

# --- draw.io -------------------------------------------------------------------------------
page1 = """<mxGraphModel dx="800" dy="600" grid="1" gridSize="10" page="1" pageWidth="827" pageHeight="1169" background="#ffffff">
  <root>
    <mxCell id="0"/>
    <mxCell id="1" parent="0"/>
    <mxCell id="start" value="Start" style="ellipse;whiteSpace=wrap;html=1;fillColor=#d5e8d4;strokeColor=#82b366;" vertex="1" parent="1">
      <mxGeometry x="40" y="40" width="120" height="60" as="geometry"/>
    </mxCell>
    <mxCell id="step" value="Read &lt;b&gt;file&lt;/b&gt;&lt;br&gt;(bytes)" style="rounded=1;whiteSpace=wrap;html=1;fillColor=#dae8fc;strokeColor=#6c8ebf;" vertex="1" parent="1">
      <mxGeometry x="40" y="160" width="120" height="60" as="geometry"/>
    </mxCell>
    <mxCell id="check" value="Valid?" style="rhombus;whiteSpace=wrap;html=1;fillColor=#fff2cc;strokeColor=#d6b656;" vertex="1" parent="1">
      <mxGeometry x="50" y="280" width="100" height="80" as="geometry"/>
    </mxCell>
    <mxCell id="db" value="Cache" style="shape=cylinder3;whiteSpace=wrap;html=1;boundedLbl=1;size=10;fillColor=#f8cecc;strokeColor=#b85450;" vertex="1" parent="1">
      <mxGeometry x="260" y="275" width="80" height="90" as="geometry"/>
    </mxCell>
    <mxCell id="lane" value="Renderer" style="swimlane;whiteSpace=wrap;html=1;startSize=23;" vertex="1" parent="1">
      <mxGeometry x="420" y="40" width="200" height="200" as="geometry"/>
    </mxCell>
    <mxCell id="inner" value="Scene" style="rounded=0;whiteSpace=wrap;html=1;" vertex="1" parent="lane">
      <mxGeometry x="40" y="60" width="120" height="50" as="geometry"/>
    </mxCell>
    <mxCell id="cloud" value="Cloud" style="ellipse;shape=cloud;whiteSpace=wrap;html=1;" vertex="1" parent="1">
      <mxGeometry x="440" y="280" width="120" height="80" as="geometry"/>
    </mxCell>
    <mxCell id="aws" value="Stencil" style="shape=mxgraph.aws4.resourceIcon;fillColor=#ED7100;strokeColor=#ffffff;" vertex="1" parent="1">
      <mxGeometry x="640" y="290" width="60" height="60" as="geometry"/>
    </mxCell>
    <mxCell id="note" value="Türkçe not: ğüşıöç" style="text;html=1;align=left;verticalAlign=top;" vertex="1" parent="1">
      <mxGeometry x="40" y="400" width="200" height="30" as="geometry"/>
    </mxCell>
    <mxCell id="e1" style="edgeStyle=orthogonalEdgeStyle;rounded=0;html=1;" edge="1" parent="1" source="start" target="step">
      <mxGeometry relative="1" as="geometry"/>
    </mxCell>
    <mxCell id="e2" value="" style="edgeStyle=orthogonalEdgeStyle;html=1;" edge="1" parent="1" source="step" target="check">
      <mxGeometry relative="1" as="geometry"/>
    </mxCell>
    <mxCell id="e3" value="yes" style="edgeStyle=orthogonalEdgeStyle;html=1;endArrow=block;endFill=1;dashed=1;" edge="1" parent="1" source="check" target="db">
      <mxGeometry relative="1" as="geometry"/>
    </mxCell>
    <mxCell id="e4" value="render" style="html=1;endArrow=open;curved=1;" edge="1" parent="1" source="db" target="inner">
      <mxGeometry relative="1" as="geometry">
        <Array as="points"><mxPoint x="380" y="200"/></Array>
      </mxGeometry>
    </mxCell>
    <UserObject label="Wrapped" link="https://example.invalid/" id="wrapped">
      <mxCell style="triangle;whiteSpace=wrap;html=1;" vertex="1" parent="1">
        <mxGeometry x="280" y="40" width="60" height="80" as="geometry"/>
      </mxCell>
    </UserObject>
  </root>
</mxGraphModel>"""
page2 = """<mxGraphModel><root><mxCell id="0"/><mxCell id="1" parent="0"/>
<mxCell id="a" value="Second page" style="rounded=1;whiteSpace=wrap;" vertex="1" parent="1"><mxGeometry x="0" y="0" width="160" height="60" as="geometry"/></mxCell>
<mxCell id="b" value="Hexagon" style="shape=hexagon;whiteSpace=wrap;fillColor=#e1d5e7;" vertex="1" parent="1"><mxGeometry x="240" y="0" width="120" height="60" as="geometry"/></mxCell>
<mxCell id="ab" style="endArrow=classic;" edge="1" parent="1" source="a" target="b"><mxGeometry relative="1" as="geometry"/></mxCell>
</root></mxGraphModel>"""
out("flow.drawio", f'<mxfile host="synthetic" version="24.0.0">\n<diagram id="p1" name="Flow">\n{page1}\n</diagram>\n<diagram id="p2" name="Second">\n{page2}\n</diagram>\n</mxfile>\n')

def drawio_compress(xml):
    enc = urllib.parse.quote(xml, safe="-_.!~*'()")  # encodeURIComponent
    c = zlib.compressobj(9, zlib.DEFLATED, -15)
    raw = c.compress(enc.encode()) + c.flush()
    return base64.b64encode(raw).decode()
out("compressed.drawio", f'<mxfile host="synthetic" compressed="true"><diagram id="c1" name="Packed">{drawio_compress(page1)}</diagram></mxfile>\n')
out("bare-model.drawio", page2)

# Pool and lanes with rotated titles, a wide bar with elbow edges, a collapsed container and
# light-dark() colours.
def v(id, value, style, x, y, w, h, parent="1", collapsed=False):
    c = ' collapsed="1"' if collapsed else ""
    return (f'<mxCell id="{id}" value="{value}" style="{style}" vertex="1" parent="{parent}"{c}>'
            f'<mxGeometry x="{x}" y="{y}" width="{w}" height="{h}" as="geometry"/></mxCell>')
def e(id, source, target, style="edgeStyle=orthogonalEdgeStyle;rounded=0;html=1;"):
    return f'<mxCell id="{id}" style="{style}" edge="1" parent="1" source="{source}" target="{target}"><mxGeometry relative="1" as="geometry"/></mxCell>'
box = "rounded=0;whiteSpace=wrap;html=1;"
lanes = "\n".join([
    v("pool", "Order handling", "swimlane;html=1;childLayout=stackLayout;horizontal=0;startSize=24;horizontalStack=0;", 0, 0, 560, 240),
    v("l1", "Customer", "swimlane;html=1;startSize=24;horizontal=0;", 24, 0, 536, 120, "pool"),
    v("l2", "Warehouse team", "swimlane;html=1;startSize=24;horizontal=0;fillColor=light-dark(#dae8fc,#1d293b);", 24, 120, 536, 120, "pool"),
    v("order", "Place order", box, 60, 30, 110, 60, "l1"),
    v("pay", "Pay", box, 360, 30, 110, 60, "l1"),
    v("ship", "Ship parcel", box + "fillColor=light-dark(#d5e8d4, rgb(31, 47, 30));", 200, 30, 110, 60, "l2"),
    e("f1", "order", "pay"), e("f2", "order", "ship"), e("f3", "ship", "pay"),
    v("bar", "Network backbone", box + "fillColor=#ffe6cc;strokeColor=#d79b00;", 0, 300, 560, 24),
    v("d1", "PC 1", box, 20, 380, 70, 50), v("d2", "PC 2", box, 245, 380, 70, 50), v("d3", "PC 3", box, 470, 380, 70, 50),
    e("b1", "d1", "bar", "edgeStyle=elbowEdgeStyle;elbow=vertical;endArrow=none;"), e("b2", "d2", "bar"), e("b3", "bar", "d3"),
    v("folded", "Archive (folded)", "swimlane;html=1;startSize=26;", 620, 300, 150, 26, "1", True),
    v("secret", "must stay invisible", box, 20, 60, 110, 60, "folded"),
    e("g1", "secret", "d3"),
])
out("lanes.drawio", f'<mxfile host="synthetic"><diagram id="l" name="Lanes"><mxGraphModel><root><mxCell id="0"/><mxCell id="1" parent="0"/>\n{lanes}\n</root></mxGraphModel></diagram></mxfile>\n')

# --- Excalidraw ----------------------------------------------------------------------------
png = base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAYAAABytg0kAAAAFklEQVR4nGP8z8Dwn4GBgYGJAQoAAB4DAgHdsnkAAAAASUVORK5CYII=")
def el(**kw):
    base = dict(id=kw.get("id", "x"), angle=0, strokeColor="#1e1e1e", backgroundColor="transparent", fillStyle="solid",
                strokeWidth=2, strokeStyle="solid", roughness=1, opacity=100, groupIds=[], frameId=None, roundness=None,
                seed=1, version=1, versionNonce=1, isDeleted=False, boundElements=None, updated=1, link=None, locked=False)
    base.update(kw)
    return base
elements = [
    el(id="r1", type="rectangle", x=0, y=0, width=200, height=100, backgroundColor="#a5d8ff", fillStyle="hachure", roundness={"type": 3}),
    el(id="t1", type="text", x=40, y=37, width=120, height=25, text="Parse JSON", originalText="Parse JSON", fontSize=20, fontFamily=1,
       textAlign="center", verticalAlign="middle", containerId="r1", lineHeight=1.25),
    el(id="e1", type="ellipse", x=300, y=0, width=160, height=100, backgroundColor="#b2f2bb", fillStyle="cross-hatch"),
    el(id="d1", type="diamond", x=300, y=180, width=160, height=120, backgroundColor="#ffec99", fillStyle="solid", strokeStyle="dashed"),
    el(id="a1", type="arrow", x=200, y=50, width=100, height=0, points=[[0, 0], [100, 0]], startArrowhead=None, endArrowhead="arrow"),
    el(id="a2", type="arrow", x=380, y=100, width=0, height=80, points=[[0, 0], [10, 40], [0, 80]], roundness={"type": 2},
       startArrowhead="dot", endArrowhead="triangle", strokeColor="#e03131"),
    el(id="l1", type="line", x=0, y=150, width=200, height=40, points=[[0, 0], [100, 40], [200, 0]], strokeStyle="dotted"),
    el(id="f1", type="freedraw", x=20, y=220, width=150, height=60, points=[[0, 0], [30, 40], [60, 10], [90, 50], [120, 0], [150, 30]],
       pressures=[], simulatePressure=True, strokeColor="#2f9e44"),
    el(id="t2", type="text", x=0, y=320, width=260, height=50, text="İkinci satır\nsecond line", originalText="İkinci satır\nsecond line",
       fontSize=16, fontFamily=2, textAlign="left", verticalAlign="top", containerId=None, lineHeight=1.25),
    el(id="i1", type="image", x=500, y=180, width=80, height=80, fileId="img1", status="saved", scale=[1, 1]),
    el(id="fr", type="frame", x=480, y=150, width=140, height=140, name="Frame A"),
    el(id="gone", type="rectangle", x=900, y=900, width=50, height=50, isDeleted=True),
]
out("sketch.excalidraw", json.dumps({"type": "excalidraw", "version": 2, "source": "synthetic", "elements": elements,
    "appState": {"gridSize": None, "viewBackgroundColor": "#ffffff"},
    "files": {"img1": {"mimeType": "image/png", "id": "img1", "dataURL": "data:image/png;base64," + base64.b64encode(png).decode(), "created": 1}}},
    ensure_ascii=False, indent=1))

# --- Graphviz ------------------------------------------------------------------------------
out("pipeline.gv", r'''// synthetic pipeline graph
digraph pipeline {
  graph [label="Dikiz pipeline", fontsize=16];
  node [shape=box, style="rounded,filled", fillcolor="#eef4ff", fontname="Helvetica"];
  edge [color="#555555"];
  subgraph cluster_parse {
    label = "Parse"; style=filled; fillcolor="#f6f6f6"; color="#999999";
    read -> decode -> tokens;
  }
  subgraph cluster_draw { label="Draw"; layout -> scene -> png; }
  tokens -> layout [label="graph"];
  read [shape=cylinder, label="read\nfile"];
  png [shape=doublecircle, fillcolor=gold];
  decode -> png [style=dashed, constraint=false];
  scene -> read [color=red];  /* back edge */
  start [shape=point]; start -> read;
  "Türkçe düğüm" -> layout;
  { rank=same; scene; "Türkçe düğüm"; }
}
''')
out("records.gv", r'''graph G {
  rankdir=LR;
  node [shape=record];
  s1 [label="<f0> left|<f1> mid\ dle|<f2> right"];
  s2 [label="{a|b|c}"];
  s3 [shape=Mrecord, label="x|{y|z}"];
  s1 -- s2 -- s3; s1 -- s3 [label="direct"];
  d [shape=diamond]; h [shape=hexagon]; e [shape=plaintext, label=<<b>html</b> label>];
  s3 -- d -- h -- e; d -- d;
}
''')

# Record fields of very different sizes: a UML class and a table row.
out("classes.gv", r'''digraph classes {
  node [shape=record, fontname="Helvetica", fontsize=12];
  edge [arrowhead=onormal];
  Animal [label="{Animal|+ name : String\l+ age : Int\l+ habitat : Optional\<Habitat\>\l# tags : Set\<String\>\l|+ eat()\l}"];
  Duck [label="{Duck|+ beakColour : String\l|+ swim()\l+ quack()\l}"];
  Fish [label="{Fish||- sizeInFeet : Int\l- canEat()\r}"];
  row [label="id|a much longer column title|ok|{x|y \| z}"];
  Duck -> Animal; Fish -> Animal; Duck -> row [style=dashed, arrowhead=vee];
}
''')

# --- SVG -----------------------------------------------------------------------------------
svg = '''<?xml version="1.0" encoding="UTF-8"?>
<svg xmlns="http://www.w3.org/2000/svg" width="120" height="80" viewBox="0 0 120 80">
  <defs><linearGradient id="g" x1="0" x2="1"><stop offset="0" stop-color="#4f8ef7"/><stop offset="1" stop-color="#8f5cf6"/></linearGradient></defs>
  <rect x="4" y="4" width="112" height="72" rx="10" fill="url(#g)"/>
  <circle cx="34" cy="40" r="18" fill="#ffffff" fill-opacity="0.85"/>
  <path d="M62 24 L104 40 L62 56 Z" fill="#ffd43b" stroke="#333" stroke-width="2"/>
</svg>
'''
out("badge.svg", svg)
out("badge.svgz", gzip.compress(svg.encode(), mtime=0), "wb")
out("viewbox-only.svg", '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 100"><rect width="200" height="100" fill="#2b8a3e"/></svg>\n')
out("styled.svg", '''<svg xmlns="http://www.w3.org/2000/svg" width="100" height="100"><style>.a{fill:#e03131}</style><rect class="a" width="100" height="100"/></svg>\n''')
out("scripted.svg", '''<svg xmlns="http://www.w3.org/2000/svg" width="60" height="60"><script>document.title="x"</script><rect width="60" height="60" fill="#1971c2"/></svg>\n''')

# --- Lottie --------------------------------------------------------------------------------
def tr():
    return {"ty": "tr", "p": {"a": 0, "k": [0, 0]}, "a": {"a": 0, "k": [0, 0]}, "s": {"a": 0, "k": [100, 100]},
            "r": {"a": 0, "k": 0}, "o": {"a": 0, "k": 100}, "sk": {"a": 0, "k": 0}, "sa": {"a": 0, "k": 0}}
ease = {"i": {"x": [0.5], "y": [1]}, "o": {"x": [0.5], "y": [0]}}
lottie = {"v": "5.7.4", "fr": 30, "ip": 0, "op": 60, "w": 200, "h": 200, "nm": "pulse", "ddd": 0, "assets": [], "markers": [],
  "layers": [
    {"ddd": 0, "ind": 1, "ty": 4, "nm": "circle", "sr": 1, "ao": 0, "ip": 0, "op": 60, "st": 0, "bm": 0,
     "ks": {"o": {"a": 0, "k": 100}, "r": {"a": 0, "k": 0}, "p": {"a": 0, "k": [100, 100, 0]}, "a": {"a": 0, "k": [0, 0, 0]},
            "s": {"a": 1, "k": [dict(t=0, s=[60, 60, 100], **ease), dict(t=30, s=[100, 100, 100], **ease), {"t": 60, "s": [60, 60, 100]}]}},
     "shapes": [{"ty": "gr", "nm": "dot", "it": [
         {"ty": "el", "nm": "e", "d": 1, "s": {"a": 0, "k": [120, 120]}, "p": {"a": 0, "k": [0, 0]}},
         {"ty": "fl", "nm": "f", "c": {"a": 0, "k": [0.2, 0.5, 0.95, 1]}, "o": {"a": 0, "k": 100}, "r": 1, "bm": 0},
         tr()]}]},
    {"ddd": 0, "ind": 2, "ty": 4, "nm": "square", "sr": 1, "ao": 0, "ip": 0, "op": 60, "st": 0, "bm": 0,
     "ks": {"o": {"a": 0, "k": 100}, "r": {"a": 1, "k": [dict(t=0, s=[0], **ease), {"t": 60, "s": [360]}]},
            "p": {"a": 0, "k": [100, 100, 0]}, "a": {"a": 0, "k": [0, 0, 0]}, "s": {"a": 0, "k": [100, 100, 100]}},
     "shapes": [{"ty": "gr", "nm": "sq", "it": [
         {"ty": "rc", "nm": "r", "d": 1, "s": {"a": 0, "k": [180, 180]}, "p": {"a": 0, "k": [0, 0]}, "r": {"a": 0, "k": 16}},
         {"ty": "st", "nm": "s", "c": {"a": 0, "k": [0.95, 0.4, 0.2, 1]}, "o": {"a": 0, "k": 100}, "w": {"a": 0, "k": 8}, "lc": 2, "lj": 2, "bm": 0},
         tr()]}]},
    # Off-centre marker (top left): catches flipped or shifted renders.
    {"ddd": 0, "ind": 3, "ty": 4, "nm": "corner", "sr": 1, "ao": 0, "ip": 0, "op": 60, "st": 0, "bm": 0,
     "ks": {"o": {"a": 0, "k": 100}, "r": {"a": 0, "k": 0}, "p": {"a": 0, "k": [40, 40, 0]}, "a": {"a": 0, "k": [0, 0, 0]},
            "s": {"a": 0, "k": [100, 100, 100]}},
     "shapes": [{"ty": "gr", "nm": "mark", "it": [
         {"ty": "rc", "nm": "r", "d": 1, "s": {"a": 0, "k": [30, 20]}, "p": {"a": 0, "k": [0, 0]}, "r": {"a": 0, "k": 0}},
         {"ty": "fl", "nm": "f", "c": {"a": 0, "k": [0.1, 0.6, 0.2, 1]}, "o": {"a": 0, "k": 100}, "r": 1, "bm": 0},
         tr()]}]}]}
lj = json.dumps(lottie, separators=(",", ":"))
out("pulse.json", lj)
buf = io.BytesIO()
with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as z:
    z.writestr("manifest.json", json.dumps({"version": "1", "generator": "synthetic", "animations": [{"id": "pulse"}]}))
    z.writestr("animations/pulse.json", lj)
out("pulse.lottie", buf.getvalue(), "wb")

# A text layer and an embedded image with four different corners: both must be upright.
def chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
def quarters(n):
    rows = b""
    for y in range(n):
        rows += b"\0" + b"".join(bytes([(224, 49, 49), (47, 158, 68), (25, 113, 194), (255, 212, 59)][(y >= n // 2) * 2 + (x >= n // 2)]) for x in range(n))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", n, n, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows, 9)) + chunk(b"IEND", b"")
def ks(x, y):
    return {"o": {"a": 0, "k": 100}, "r": {"a": 0, "k": 0}, "p": {"a": 0, "k": [x, y, 0]}, "a": {"a": 0, "k": [0, 0, 0]}, "s": {"a": 0, "k": [100, 100, 100]}}
common = {"ddd": 0, "sr": 1, "ao": 0, "ip": 0, "op": 30, "st": 0, "bm": 0}
out("labels.json", json.dumps({"assets": [{"id": "quarters", "w": 80, "h": 80, "u": "", "e": 1, "p": "data:image/png;base64," + base64.b64encode(quarters(80)).decode()}],
    "ddd": 0, "fonts": {"list": [{"fName": "Helvetica-Bold", "fFamily": "Helvetica", "fStyle": "Bold", "ascent": 72}]},
    "fr": 30, "h": 200, "ip": 0, "layers": [
        {"ind": 1, "ty": 5, "nm": "text", "ks": ks(20, 60), **common,
         "t": {"d": {"k": [{"t": 0, "s": {"s": 48, "f": "Helvetica-Bold", "t": "FLIP", "j": 0, "tr": 0, "lh": 57, "ls": 0, "fc": [0.1, 0.1, 0.1]}}]},
               "p": {}, "m": {"g": 1, "a": {"a": 0, "k": [0, 0]}}, "a": []}},
        {"ind": 2, "ty": 2, "nm": "picture", "refId": "quarters", "ks": ks(20, 100), **common},
        {"ind": 3, "ty": 4, "nm": "bar", "ks": ks(150, 150), **common, "shapes": [{"ty": "gr", "nm": "g", "it": [
            {"ty": "rc", "nm": "r", "d": 1, "s": {"a": 0, "k": [60, 20]}, "p": {"a": 0, "k": [0, 0]}, "r": {"a": 0, "k": 0}},
            {"ty": "fl", "nm": "f", "c": {"a": 0, "k": [0.5, 0.3, 0.9, 1]}, "o": {"a": 0, "k": 100}, "r": 1, "bm": 0}, tr()]}]}],
    "nm": "labels", "op": 30, "v": "5.7.4", "w": 200}, separators=(",", ":")))

# --- Rive (synthetic header + objects; property keys as in the published runtime) ----------
def varuint(n):
    b = bytearray()
    while True:
        x = n & 0x7f; n >>= 7
        b.append(x | (0x80 if n else 0))
        if not n: return bytes(b)
def rstr(s):
    e = s.encode(); return varuint(len(e)) + e
riv = bytearray(b"RIVE") + varuint(7) + varuint(0) + varuint(4242)
for k in (4, 7, 8, 55, 5): riv += varuint(k)
riv += varuint(0)
riv += struct.pack("<I", 1 | (2 << 2) | (2 << 4) | (1 << 6)) + struct.pack("<I", 0)
riv += varuint(23) + varuint(0)                                                   # Backboard
riv += varuint(1) + varuint(4) + rstr("Main") + varuint(7) + struct.pack("<f", 500) + varuint(8) + struct.pack("<f", 400) + varuint(0)
riv += varuint(31) + varuint(55) + rstr("idle") + varuint(0)                      # LinearAnimation
riv += varuint(53) + varuint(55) + rstr("State Machine 1") + varuint(0)          # StateMachine
out("hero.riv", bytes(riv), "wb")
print("ok")
