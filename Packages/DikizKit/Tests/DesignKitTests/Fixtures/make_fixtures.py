#!/usr/bin/env python3
"""Writes the synthetic DesignKit fixtures (no real user files, stdlib only plus macOS `sips`
for one JPEG). Deterministic: fixed zip timestamps and gzip mtime. Run from anywhere:

    python3 -I Packages/DikizKit/Tests/DesignKitTests/Fixtures/make_fixtures.py
"""
import base64, gzip, io, json, os, plistlib, struct, subprocess, sys, tempfile, zipfile, zlib

HERE = os.path.dirname(os.path.abspath(__file__))
STAMP = (2026, 12, 19, 0, 0, 0)


def png(w, h, fn, alpha=True):
    rows = []
    for y in range(h):
        row = bytearray(b"\x00")
        for x in range(w):
            px = tuple(max(0, min(255, int(v))) for v in fn(x, y))
            row += bytes(px if alpha else px[:3])
        rows.append(bytes(row))
    raw = b"".join(rows)

    def chunk(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)

    ihdr = struct.pack(">IIBBBBB", w, h, 8, 6 if alpha else 2, 0, 0, 0)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")


def art(w, h, hue=0):
    """Gradient sky, a sun disc and a dark ground: easy to recognise in goldens."""
    def fn(x, y):
        cx, cy, r = w * 0.65, h * 0.35, min(w, h) * 0.18
        if (x - cx) ** 2 + (y - cy) ** 2 <= r * r:
            return (250, 200 - hue, 60, 255)
        if y > h * 0.72:
            return (40 + hue, 90, 60, 255)
        t = y / max(1, h - 1)
        return (int(60 + 120 * t), int(120 + 60 * t), int(220 - 80 * t) - hue // 2, 255)
    return png(w, h, fn)


def page(w, h, lines=6):
    """A white document page with grey text bars."""
    def fn(x, y):
        m = w // 8
        for i in range(lines):
            top = m + i * (h - 2 * m) // (lines + 1)
            if top <= y < top + max(2, h // 40) and m <= x < w - m - (i % 3) * w // 6:
                return (120, 120, 130, 255)
        return (255, 255, 255, 255)
    return png(w, h, fn)


def write_zip(name, entries, stored_first=None):
    path = os.path.join(HERE, name)
    with zipfile.ZipFile(path, "w") as z:
        if stored_first:
            zi = zipfile.ZipInfo(stored_first[0], STAMP)
            zi.compress_type = zipfile.ZIP_STORED
            z.writestr(zi, stored_first[1])
        for n, data in entries:
            zi = zipfile.ZipInfo(n, STAMP)
            zi.compress_type = zipfile.ZIP_DEFLATED
            z.writestr(zi, data)
    return path


def jpeg_from_png(data):
    with tempfile.TemporaryDirectory() as d:
        src, dst = os.path.join(d, "a.png"), os.path.join(d, "a.jpg")
        open(src, "wb").write(data)
        subprocess.run(["sips", "-s", "format", "jpeg", "-s", "formatOptions", "70", src, "--out", dst],
                       check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        return open(dst, "rb").read()


# --- Krita -----------------------------------------------------------------------------------
def krita():
    maindoc = """<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE DOC PUBLIC '-//KDE//DTD krita 2.0//EN' 'http://www.calligra.org/DTD/krita-2.0.dtd'>
<DOC xmlns="http://www.calligra.org/DTD/krita" syntaxVersion="2.0" editor="Krita" kritaVersion="5.2.2">
 <IMAGE width="96" height="64" name="Unnamed" mime="application/x-kra" colorspacename="RGBA" x-res="300" y-res="300">
  <layers>
   <layer name="Ink" nodetype="paintlayer" visible="1" opacity="255" filename="layer3"/>
   <layer name="Colors" nodetype="grouplayer" visible="1" opacity="255">
    <layers>
     <layer name="Flat" nodetype="paintlayer" visible="1" filename="layer2"/>
     <layer name="Shadow &amp; light" nodetype="paintlayer" visible="0" filename="layer4">
      <masks><mask name="Transparency Mask" nodetype="transparencymask"/></masks>
     </layer>
    </layers>
   </layer>
   <layer name="Background" nodetype="paintlayer" visible="1" filename="layer1"/>
  </layers>
 </IMAGE>
</DOC>
"""
    info = """<?xml version="1.0" encoding="UTF-8"?>
<document-info xmlns="http://www.calligra.org/DTD/document-info"><about><title>Sunset study</title><description></description></about><author><full-name>Synthetic Author</full-name></author></document-info>
"""
    write_zip("sample.kra", [("maindoc.xml", maindoc), ("documentinfo.xml", info),
                             ("mergedimage.png", art(96, 64)), ("preview.png", art(48, 32))],
              stored_first=("mimetype", "application/x-krita"))


# --- OpenRaster ------------------------------------------------------------------------------
def openraster():
    stack = """<?xml version='1.0' encoding='UTF-8'?>
<image version="0.0.6" w="80" h="60">
 <stack>
  <layer name="Lines" src="data/lines.png" visibility="visible" opacity="1.0" x="0" y="0"/>
  <stack name="Paint" visibility="hidden">
   <layer name="Base colour" src="data/base.png" visibility="visible"/>
  </stack>
  <layer name="Paper" src="data/paper.png" visibility="visible"/>
 </stack>
</image>
"""
    tiny = png(4, 4, lambda x, y: (255, 255, 255, 255))
    write_zip("sample.ora", [("stack.xml", stack), ("mergedimage.png", art(80, 60, 30)),
                             ("Thumbnails/thumbnail.png", art(40, 30, 30)),
                             ("data/lines.png", tiny), ("data/base.png", tiny), ("data/paper.png", tiny)],
              stored_first=("mimetype", "image/openraster"))


# --- Sketch ----------------------------------------------------------------------------------
def sketch():
    meta = {"commit": "0000000", "pagesAndArtboards": {
        "P2": {"name": "Icons", "artboards": {"A3": {"name": "Icon 16"}}},
        "P1": {"name": "Home", "artboards": {"A1": {"name": "Desktop"}, "A2": {"name": "Mobile"}}}},
        "version": 146, "compatibilityVersion": 99, "app": "com.bohemiancoding.sketch3", "autosaved": 0,
        "variant": "NONAPPSTORE", "appVersion": "2025.1", "build": 200000}
    document = {"_class": "document", "do_objectID": "D", "pages": [
        {"_class": "MSJSONFileReference", "_ref_class": "MSImmutablePage", "_ref": "pages/P1"},
        {"_class": "MSJSONFileReference", "_ref_class": "MSImmutablePage", "_ref": "pages/P2"}]}
    write_zip("sample.sketch", [("previews/preview.png", art(120, 80, 60)),
                                ("meta.json", json.dumps(meta, sort_keys=True)),
                                ("document.json", json.dumps(document, sort_keys=True)),
                                ("pages/P1.json", '{"_class":"page","name":"Home"}'),
                                ("pages/P2.json", '{"_class":"page","name":"Icons"}'),
                                ("user.json", "{}")])


# --- Procreate -------------------------------------------------------------------------------
def procreate():
    U = plistlib.UID
    objs = ["$null",
            {"$class": U(7), "name": U(2), "size": U(3), "layers": U(4), "strokeCount": 42,
             "SilicaDocumentArchiveDPIKey": 132.0, "orientation": 1},
            "Portrait study", "{2048, 1536}",
            {"$class": U(9), "NS.objects": [U(5), U(6)]},
            {"$class": U(8), "name": U(10), "hidden": False, "opacity": 1.0},
            {"$class": U(8), "name": U(11), "hidden": True, "opacity": 0.5},
            {"$classname": "SilicaDocument", "$classes": ["SilicaDocument", "NSObject"]},
            {"$classname": "SilicaLayer", "$classes": ["SilicaLayer", "NSObject"]},
            {"$classname": "NSArray", "$classes": ["NSArray", "NSObject"]},
            "Line art", "Sketch layer"]
    archive = {"$version": 100000, "$archiver": "NSKeyedArchiver", "$top": {"root": U(1)}, "$objects": objs}
    write_zip("sample.procreate", [("Document.archive", plistlib.dumps(archive, fmt=plistlib.FMT_BINARY, sort_keys=True)),
                                   ("QuickLook/Thumbnail.png", art(64, 48, 90))])


# --- Aseprite --------------------------------------------------------------------------------
def ase_string(s):
    b = s.encode("utf-8")
    return struct.pack("<H", len(b)) + b


def ase_chunk(t, data):
    return struct.pack("<IH", len(data) + 6, t) + data


def ase_frame(chunks, duration):
    body = b"".join(chunks)
    return struct.pack("<IHHHHI", 16 + len(body), 0xF1FA, len(chunks), duration, 0, len(chunks)) + body


def ase_header(size, frames, w, h, depth, flags, transparent=0, ncolors=0):
    hdr = struct.pack("<IHHHHHIHIIB3sHBBhhHH84s", size, 0xA5E0, frames, w, h, depth, flags, 100, 0, 0,
                      transparent, b"\0\0\0", ncolors, 1, 1, 0, 0, 16, 16, b"\0" * 84)
    assert len(hdr) == 128
    return hdr


def layer(name, flags=1, ltype=0, level=0, opacity=255, blend=0):
    return ase_chunk(0x2004, struct.pack("<HHHHHHB3s", flags, ltype, level, 0, 0, blend, opacity, b"\0\0\0") + ase_string(name))


def cel(layer_index, x, y, w, h, pixels, compressed, opacity=255):
    head = struct.pack("<HhhBHh5s", layer_index, x, y, opacity, 2 if compressed else 0, 0, b"\0" * 5)
    body = struct.pack("<HH", w, h) + (zlib.compress(pixels) if compressed else pixels)
    return ase_chunk(0x2005, head + body)


def aseprite():
    W = H = 16
    sky = b"".join(bytes((40 + 8 * y, 120, 200, 255)) for y in range(H) for x in range(W))
    eyes = bytes((255, 255, 255, 255)) * 2 + bytes((0, 0, 0, 0)) * 2 + bytes((255, 255, 255, 255)) * 2 + bytes((0, 0, 0, 0)) * 2
    eyes = eyes + eyes  # 4x4? keep 8 px wide x 2 high
    hidden = bytes((255, 0, 0, 255)) * 16
    pal = struct.pack("<III8s", 4, 0, 3, b"\0" * 8) + b"".join(struct.pack("<HBBBB", 0, *c) for c in
                                                               [(0, 0, 0, 255), (255, 255, 255, 255), (40, 120, 200, 255), (255, 0, 0, 255)])
    tags = struct.pack("<H8s", 1, b"\0" * 8) + struct.pack("<HHBH6s3sB", 0, 1, 0, 0, b"\0" * 6, b"\0\0\0", 0) + ase_string("idle")
    frame0 = ase_frame([
        ase_chunk(0x2019, pal),
        layer("Background", flags=1 | 8),
        layer("Face", ltype=1),
        layer("Eyes", level=1, opacity=255),
        layer("Hidden", flags=0, level=1),
        ase_chunk(0x2018, tags),
        cel(0, 0, 0, W, H, sky, compressed=False),
        cel(2, 4, 6, 8, 2, eyes, compressed=True),
        cel(3, 0, 0, 4, 4, hidden, compressed=True),
    ], 100)
    frame1 = ase_frame([ase_chunk(0x2005, struct.pack("<HhhBHh5sH", 0, 0, 0, 255, 1, 0, b"\0" * 5, 0))], 120)
    body = frame0 + frame1
    data = ase_header(128 + len(body), 2, W, H, 32, 1) + body
    open(os.path.join(HERE, "sample.aseprite"), "wb").write(data)

    # Indexed 8x8 with an old-style palette chunk (0x0004) and transparent index 0.
    pixels = bytes(((x + y) % 3) for y in range(8) for x in range(8))
    oldpal = struct.pack("<HBB", 1, 0, 3) + bytes((0, 0, 0, 230, 80, 40, 40, 160, 90))
    frame = ase_frame([ase_chunk(0x0004, oldpal), layer("Pixels"), cel(0, 0, 0, 8, 8, pixels, compressed=True)], 100)
    data = ase_header(128 + len(frame), 1, 8, 8, 8, 1, transparent=0, ncolors=3) + frame
    open(os.path.join(HERE, "indexed.ase"), "wb").write(data)


# --- Adobe Swatch Exchange (.ase that is not Aseprite) ---------------------------------------
def swatches():
    def name(s):
        u = (s + "\0").encode("utf-16-be")
        return struct.pack(">H", len(u) // 2) + u

    def block(t, data):
        return struct.pack(">HI", t, len(data)) + data

    def color(n, model, values, kind=2):
        return block(0x0001, name(n) + model.encode() + b"".join(struct.pack(">f", v) for v in values) + struct.pack(">H", kind))

    blocks = [block(0xC001, name("Brand")),
              color("Ocean", "RGB ", (0.1, 0.4, 0.8)),
              color("Sand", "RGB ", (0.95, 0.85, 0.6)),
              color("Print red", "CMYK", (0.0, 0.9, 0.8, 0.05)),
              block(0xC002, b""),
              color("Mid grey", "Gray", (0.5,)),
              color("Lab green", "LAB ", (0.6, -40.0, 30.0))]
    data = b"ASEF" + struct.pack(">HHI", 1, 0, len(blocks)) + b"".join(blocks)
    open(os.path.join(HERE, "swatches.ase"), "wb").write(data)


# --- XMind -----------------------------------------------------------------------------------
def xmind():
    content = [{"id": "s1", "class": "sheet", "title": "Plan", "rootTopic": {"id": "r", "title": "Dikiz", "children": {"attached": [
        {"id": "a", "title": "Previews", "children": {"attached": [{"id": "a1", "title": "Design"}, {"id": "a2", "title": "Ebook"}]}},
        {"id": "b", "title": "Thumbnails"}]}}},
        {"id": "s2", "class": "sheet", "title": "Second", "rootTopic": {"id": "r2", "title": "Ideas"}}]
    write_zip("sample.xmind", [("content.json", json.dumps(content)), ("metadata.json", '{"creator":{"name":"Vana","version":"24.0"}}'),
                               ("manifest.json", '{"file-entries":{"content.json":{},"metadata.json":{}}}'),
                               ("Thumbnails/thumbnail.png", art(64, 40, 120))])
    legacy = """<?xml version="1.0" encoding="UTF-8" standalone="no"?>
<xmap-content xmlns="urn:xmind:xmap:xmlns:content:2.0" version="2.0">
 <sheet id="s1"><topic id="t0"><title>Central idea</title><children><topics type="attached">
  <topic id="t1"><title>Branch one</title><children><topics type="attached"><topic id="t11"><title>Leaf</title></topic></topics></children></topic>
  <topic id="t2"><title>Branch two</title></topic>
 </topics></children></topic><title>Legacy sheet</title></sheet>
</xmap-content>
"""
    write_zip("legacy.xmind", [("content.xml", legacy), ("META-INF/manifest.xml", "<manifest/>")])


# --- Adobe XD --------------------------------------------------------------------------------
def xd():
    manifest = {"name": "Landing page", "children": [{"name": "artwork", "children": [
        {"path": "artboard-11111111", "name": "Desktop 1440"}, {"path": "artboard-22222222", "name": "Phone"},
        {"path": "pasteboard", "name": "pasteboard"}]}]}
    write_zip("sample.xd", [("manifest", json.dumps(manifest)), ("preview.png", art(100, 70, 150)),
                            ("thumbnail.png", art(50, 35, 150))],
              stored_first=("mimetype", "application/vnd.adobe.sparkler.project+dcxucf"))


# --- InDesign (.indd: database GUID header + XMP packets) ------------------------------------
def indesign():
    p1, p2 = jpeg_from_png(page(60, 80, 5)), jpeg_from_png(art(60, 80, 200))
    def b64(d):
        s = base64.b64encode(d).decode()
        return "&#xA;".join(s[i:i + 76] for i in range(0, len(s), 76))
    placed = """<x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
<rdf:Description rdf:about="" xmlns:xmp="http://ns.adobe.com/xap/1.0/" xmp:CreatorTool="Adobe Photoshop 26.0"/></rdf:RDF></x:xmpmeta>"""
    doc = f"""<?xpacket begin="\ufeff" id="W5M0MpCehiHzreSzNTczkc9d"?>
<x:xmpmeta xmlns:x="adobe:ns:meta/" x:xmptk="Adobe XMP Core 9.1">
 <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
  <rdf:Description rdf:about="" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:xmp="http://ns.adobe.com/xap/1.0/"
    xmlns:xmpGImg="http://ns.adobe.com/xap/1.0/g/img/" xmlns:xmpTPg="http://ns.adobe.com/xap/1.0/t/pg/"
    xmlns:stDim="http://ns.adobe.com/xap/1.0/sType/Dimensions#" xmlns:stFnt="http://ns.adobe.com/xap/1.0/sType/Font#">
   <dc:title><rdf:Alt><rdf:li xml:lang="x-default">Spring brochure</rdf:li></rdf:Alt></dc:title>
   <xmp:CreatorTool>Adobe InDesign 20.0 (Macintosh)</xmp:CreatorTool>
   <xmp:CreateDate>2026-03-01T09:30:00+01:00</xmp:CreateDate>
   <xmp:ModifyDate>2026-03-02T17:45:00+01:00</xmp:ModifyDate>
   <xmpTPg:NPages>2</xmpTPg:NPages>
   <xmpTPg:MaxPageSize rdf:parseType="Resource"><stDim:w>210.0</stDim:w><stDim:h>297.0</stDim:h><stDim:unit>Millimeters</stDim:unit></xmpTPg:MaxPageSize>
   <xmpTPg:Fonts><rdf:Bag>
    <rdf:li rdf:parseType="Resource"><stFnt:fontName>MinionPro-Regular</stFnt:fontName><stFnt:fontFamily>Minion Pro</stFnt:fontFamily><stFnt:fontFace>Regular</stFnt:fontFace></rdf:li>
    <rdf:li rdf:parseType="Resource"><stFnt:fontName>MyriadPro-Bold</stFnt:fontName><stFnt:fontFamily>Myriad Pro</stFnt:fontFamily><stFnt:fontFace>Bold</stFnt:fontFace></rdf:li>
   </rdf:Bag></xmpTPg:Fonts>
   <xmp:PageInfo><rdf:Seq>
    <rdf:li rdf:parseType="Resource"><xmpGImg:pageNumber>1</xmpGImg:pageNumber><xmpGImg:format>JPEG</xmpGImg:format><xmpGImg:width>60</xmpGImg:width><xmpGImg:height>80</xmpGImg:height><xmpGImg:image>{b64(p1)}</xmpGImg:image></rdf:li>
    <rdf:li rdf:parseType="Resource"><xmpGImg:pageNumber>2</xmpGImg:pageNumber><xmpGImg:format>JPEG</xmpGImg:format><xmpGImg:width>60</xmpGImg:width><xmpGImg:height>80</xmpGImg:height><xmpGImg:image>{b64(p2)}</xmpGImg:image></rdf:li>
   </rdf:Seq></xmp:PageInfo>
  </rdf:Description>
 </rdf:RDF>
</x:xmpmeta>
<?xpacket end="r"?>"""
    guid = bytes([0x06, 0x06, 0xED, 0xF5, 0xD8, 0x1D, 0x46, 0xE5, 0xBD, 0x31, 0xEF, 0xE7, 0xFE, 0x74, 0xB7, 0x1D])
    junk = bytes((i * 37 + 11) % 251 for i in range(3000))
    data = guid + b"DOCUMENT" + b"\0" * 8 + junk + placed.encode() + junk[:700] + doc.encode() + junk[:500]
    open(os.path.join(HERE, "sample.indd"), "wb").write(data)


# --- IDML ------------------------------------------------------------------------------------
def idml():
    designmap = """<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<?aid style="50" type="document" readerVersion="6.0" featureSet="257" product="20.0(80)" ?>
<Document xmlns:idPkg="http://ns.adobe.com/AdobeInDesign/idml/1.0/packaging" DOMVersion="20.0" Self="d">
 <idPkg:Graphic src="Resources/Graphic.xml"/>
 <idPkg:Fonts src="Resources/Fonts.xml"/>
 <idPkg:Spread src="Spreads/Spread_u1.xml"/>
 <idPkg:Story src="Stories/Story_u10.xml"/>
 <idPkg:Story src="Stories/Story_u11.xml"/>
</Document>
"""
    spread = """<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<idPkg:Spread xmlns:idPkg="http://ns.adobe.com/AdobeInDesign/idml/1.0/packaging" DOMVersion="20.0">
 <Spread Self="u1" PageCount="2"><Page Self="u5" Name="1"/><Page Self="u6" Name="2"/><TextFrame Self="u20" ParentStory="u10"/></Spread>
</idPkg:Spread>
"""
    def story(sid, paras):
        body = "".join(f'<ParagraphStyleRange AppliedParagraphStyle="ParagraphStyle/{s}"><CharacterStyleRange><Content>{t}</Content><Br/></CharacterStyleRange></ParagraphStyleRange>' for s, t in paras)
        return f'<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<idPkg:Story xmlns:idPkg="http://ns.adobe.com/AdobeInDesign/idml/1.0/packaging" DOMVersion="20.0"><Story Self="{sid}">{body}</Story></idPkg:Story>\n'
    fonts = """<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<idPkg:Fonts xmlns:idPkg="http://ns.adobe.com/AdobeInDesign/idml/1.0/packaging" DOMVersion="20.0">
 <FontFamily Self="f1" Name="Minion Pro"/><FontFamily Self="f2" Name="Myriad Pro"/>
</idPkg:Fonts>
"""
    write_zip("sample.idml", [("designmap.xml", designmap), ("Spreads/Spread_u1.xml", spread),
                              ("Stories/Story_u10.xml", story("u10", [("Heading 1", "Spring catalogue"), ("Body", "Fresh designs for the season &amp; more.")])),
                              ("Stories/Story_u11.xml", story("u11", [("Body", "Second story text."), ("Caption", "Photo: synthetic")])),
                              ("Resources/Fonts.xml", fonts), ("Resources/Graphic.xml", "<idPkg:Graphic/>"),
                              ("META-INF/container.xml", "<container/>")],
              stored_first=("mimetype", "application/vnd.adobe.indesign-idml-package"))


# --- OmniGraffle -----------------------------------------------------------------------------
def graffle():
    plist = {"ApplicationVersion": ["com.omnigroup.OmniGraffle7", "202.12.0.0"],
             "Sheets": [{"SheetTitle": "Overview", "GraphicsList": [{"Class": "ShapedGraphic"}, {"Class": "LineGraphic"}]},
                        {"SheetTitle": "Details", "GraphicsList": [{"Class": "ShapedGraphic"}]}],
             "QuickLookThumbnail": art(64, 48, 170)}
    raw = plistlib.dumps(plist, fmt=plistlib.FMT_XML, sort_keys=True)
    buf = io.BytesIO()
    with gzip.GzipFile(fileobj=buf, mode="wb", mtime=0) as g:
        g.write(raw)
    open(os.path.join(HERE, "sample.graffle"), "wb").write(buf.getvalue())
    plain = {"ApplicationVersion": ["com.omnigroup.OmniGraffle7", "202.12.0.0"], "SheetTitle": "Canvas 1",
             "GraphicsList": [{"Class": "ShapedGraphic"}]}
    write_zip("zipped.graffle", [("data.plist", plistlib.dumps(plain, fmt=plistlib.FMT_XML, sort_keys=True)),
                                 ("preview.jpeg", jpeg_from_png(art(90, 60, 170)))])


if __name__ == "__main__":
    for f in (krita, openraster, sketch, procreate, aseprite, swatches, xmind, xd, indesign, idml, graffle):
        f()
    print("fixtures written to", HERE)
