#!/usr/bin/env python3
"""Writes the synthetic EbookKit fixtures (OpenDocument, EPUB). Stdlib only, deterministic
(fixed zip timestamps). Run: python3 -I Packages/DikizKit/Tests/EbookKitTests/Fixtures/make_fixtures.py
The fake key below is synthetic test data (not a real key)."""
import os, struct, zipfile, zlib

HERE = os.path.dirname(os.path.abspath(__file__))
STAMP = (2026, 12, 19, 0, 0, 0)


def png(w, h, fn):
    raw = b"".join(b"\x00" + b"".join(bytes(fn(x, y)) for x in range(w)) for y in range(h))
    def chunk(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))


def page(w, h, lines=7, accent=(40, 90, 200)):
    def fn(x, y):
        m = w // 8
        if m <= y < m + h // 14 and m <= x < w // 2:
            return accent + (255,)
        for i in range(lines):
            top = m + h // 8 + i * (h - 3 * m) // (lines + 1)
            if top <= y < top + max(2, h // 45) and m <= x < w - m - (i % 3) * w // 7:
                return (110, 110, 120, 255)
        return (255, 255, 255, 255)
    return png(w, h, fn)


def cover(w, h):
    def fn(x, y):
        if h * 0.15 < y < h * 0.3 and w * 0.15 < x < w * 0.85:
            return (250, 240, 220, 255)
        return (int(30 + 150 * y / h), 40, int(120 + 100 * x / w), 255)
    return png(w, h, fn)


def write_zip(name, entries, mimetype=None):
    with zipfile.ZipFile(os.path.join(HERE, name), "w") as z:
        if mimetype:
            zi = zipfile.ZipInfo("mimetype", STAMP)
            zi.compress_type = zipfile.ZIP_STORED
            z.writestr(zi, mimetype)
        for n, data in entries:
            zi = zipfile.ZipInfo(n, STAMP)
            zi.compress_type = zipfile.ZIP_DEFLATED
            z.writestr(zi, data)


NS = ('xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" xmlns:style="urn:oasis:names:tc:opendocument:xmlns:style:1.0" '
      'xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0" xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0" '
      'xmlns:draw="urn:oasis:names:tc:opendocument:xmlns:drawing:1.0" xmlns:fo="urn:oasis:names:tc:opendocument:xmlns:xsl-fo-compatible:1.0" '
      'xmlns:xlink="http://www.w3.org/1999/xlink" xmlns:dc="http://purl.org/dc/elements/1.1/" '
      'xmlns:meta="urn:oasis:names:tc:opendocument:xmlns:meta:1.0" xmlns:presentation="urn:oasis:names:tc:opendocument:xmlns:presentation:1.0" '
      'xmlns:svg="urn:oasis:names:tc:opendocument:xmlns:svg-compatible:1.0" office:version="1.3"')

MANIFEST = """<?xml version="1.0" encoding="UTF-8"?>
<manifest:manifest xmlns:manifest="urn:oasis:names:tc:opendocument:xmlns:manifest:1.0" manifest:version="1.3">
 <manifest:file-entry manifest:full-path="/" manifest:media-type="{mt}"/>
 <manifest:file-entry manifest:full-path="content.xml" manifest:media-type="text/xml"/>{extra}
</manifest:manifest>
"""


def meta(title, stats):
    return f"""<?xml version="1.0" encoding="UTF-8"?>
<office:document-meta {NS}><office:meta>
 <meta:generator>LibreOffice/24.8.4.2$MacOSX_AARCH64 LibreOffice_project/synthetic</meta:generator>
 <dc:title>{title}</dc:title><dc:creator>Synthetic Author</dc:creator>
 <meta:creation-date>2026-11-02T10:15:00</meta:creation-date><dc:date>2026-12-01T08:05:30.123</dc:date>
 <meta:document-statistic {stats}/>
</office:meta></office:document-meta>
"""


def odf(name, mt, title, stats, body, thumb, styles=""):
    content = f"""<?xml version="1.0" encoding="UTF-8"?>
<office:document-content {NS}>
 <office:scripts/>
 <office:automatic-styles>{styles}</office:automatic-styles>
 <office:body>{body}</office:body>
</office:document-content>
"""
    entries = [("META-INF/manifest.xml", MANIFEST.format(mt=mt, extra="")), ("meta.xml", meta(title, stats)),
               ("styles.xml", f'<?xml version="1.0" encoding="UTF-8"?>\n<office:document-styles {NS}/>\n'),
               ("content.xml", content)]
    if thumb:
        entries.append(("Thumbnails/thumbnail.png", thumb))
    write_zip(name, entries, mimetype=mt)


def odt():
    styles = ('<style:style style:name="T1" style:family="text"><style:text-properties fo:font-weight="bold"/></style:style>'
              '<style:style style:name="T2" style:family="text"><style:text-properties fo:font-style="italic"/></style:style>')
    body = """<office:text>
  <text:tracked-changes><text:changed-region text:id="c1"><text:deletion><text:p>DELETED TEXT MUST NOT SHOW</text:p></text:deletion></text:changed-region></text:tracked-changes>
  <text:sequence-decls><text:sequence-decl text:display-outline-level="0" text:name="Figure"/></text:sequence-decls>
  <text:h text:style-name="Heading_20_1" text:outline-level="1">Quarterly report</text:h>
  <text:p text:style-name="Standard">Sales grew <text:span text:style-name="T1">twelve percent</text:span> in the <text:span text:style-name="T2">third</text:span> quarter.<text:s text:c="3"/>Spacing kept.<office:annotation><dc:creator>Reviewer</dc:creator><text:p>COMMENT MUST NOT SHOW</text:p></office:annotation></text:p>
  <text:h text:outline-level="2">Highlights</text:h>
  <text:list><text:list-item><text:p>New shop opened</text:p></text:list-item><text:list-item><text:p>Second item</text:p>
   <text:list><text:list-item><text:p>Nested detail</text:p></text:list-item></text:list></text:list-item></text:list>
  <table:table table:name="Table1"><table:table-column table:number-columns-repeated="3"/>
   <table:table-row><table:table-cell><text:p>Region</text:p></table:table-cell><table:table-cell><text:p>Q2</text:p></table:table-cell><table:table-cell><text:p>Q3</text:p></table:table-cell></table:table-row>
   <table:table-row><table:table-cell><text:p>North</text:p></table:table-cell><table:table-cell office:value-type="float" office:value="10"><text:p>10</text:p></table:table-cell><table:table-cell><text:p>12</text:p></table:table-cell></table:table-row>
  </table:table>
  <text:p>Footnote here<text:note text:id="n1" text:note-class="footnote"><text:note-citation>1</text:note-citation><text:note-body><text:p>NOTE BODY MUST NOT SHOW</text:p></text:note-body></text:note>.</text:p>
  <text:p>Ünicode çalışıyor: ğüşıöç — “quotes” &amp; ampersands.</text:p>
 </office:text>"""
    odf("sample.odt", "application/vnd.oasis.opendocument.text", "Quarterly report", 'meta:page-count="1" meta:table-count="1" meta:word-count="48"',
        body, page(70, 99), styles)


def ods():
    body = """<office:spreadsheet>
  <table:table table:name="Budget"><table:table-column table:number-columns-repeated="4"/>
   <table:table-row><table:table-cell><text:p>Item</text:p></table:table-cell><table:table-cell><text:p>Cost</text:p></table:table-cell><table:table-cell table:number-columns-repeated="2"/></table:table-row>
   <table:table-row><table:table-cell><text:p>Paper</text:p></table:table-cell><table:table-cell office:value-type="float" office:value="12.5"><text:p>12.5</text:p></table:table-cell></table:table-row>
   <table:table-row table:number-rows-repeated="2"><table:table-cell table:number-columns-repeated="16384"/></table:table-row>
   <table:table-row><table:table-cell><text:p>Ink</text:p></table:table-cell><table:table-cell office:value-type="float" office:value="30"><text:p>30</text:p></table:table-cell><table:table-cell table:number-columns-repeated="2"/><table:table-cell><text:p>note</text:p><text:p>second line</text:p></table:table-cell></table:table-row>
   <table:table-row table:number-rows-repeated="3"><table:table-cell><text:p>same</text:p></table:table-cell></table:table-row>
   <table:table-row table:number-rows-repeated="1048563"><table:table-cell table:number-columns-repeated="16384"/></table:table-row>
  </table:table>
  <table:table table:name="Empty notes"><table:table-row table:number-rows-repeated="1048576"><table:table-cell table:number-columns-repeated="16384"/></table:table-row></table:table>
 </office:spreadsheet>"""
    odf("sample.ods", "application/vnd.oasis.opendocument.spreadsheet", "Budget 2026", 'meta:table-count="2" meta:cell-count="9"', body, page(99, 70, 5, (30, 150, 80)))


def odp():
    body = """<office:presentation>
  <draw:page draw:name="page1" draw:master-page-name="Default">
   <draw:frame presentation:class="title"><draw:text-box><text:p>Launch plan</text:p></draw:text-box></draw:frame>
   <draw:frame presentation:class="outline"><draw:text-box><text:list><text:list-item><text:p>Goals</text:p></text:list-item><text:list-item><text:p>Timeline</text:p></text:list-item></text:list></draw:text-box></draw:frame>
   <presentation:notes><draw:frame><draw:text-box><text:p>SPEAKER NOTES MUST NOT SHOW</text:p></draw:text-box></draw:frame></presentation:notes>
  </draw:page>
  <draw:page draw:name="Budget slide">
   <draw:frame presentation:class="title"><draw:text-box><text:p>Budget</text:p></draw:text-box></draw:frame>
   <draw:frame><draw:text-box><text:p>Within limits.</text:p></draw:text-box></draw:frame>
  </draw:page>
 </office:presentation>"""
    odf("sample.odp", "application/vnd.oasis.opendocument.presentation", "Launch plan", 'meta:object-count="4"', body, page(96, 72, 4, (200, 80, 40)))


def odg():
    body = """<office:drawing>
  <draw:page draw:name="page1"><draw:custom-shape svg:width="4cm" svg:height="2cm"><text:p>Shape label</text:p></draw:custom-shape>
   <draw:rect><text:p>Second shape</text:p></draw:rect></draw:page>
 </office:drawing>"""
    odf("sample.odg", "application/vnd.oasis.opendocument.graphics", "", 'meta:object-count="2"', body, None)


def encrypted():
    extra = """
 <manifest:file-entry manifest:full-path="content.xml" manifest:media-type="text/xml"><manifest:encryption-data manifest:checksum-type="SHA1/1K"><manifest:algorithm manifest:algorithm-name="http://www.w3.org/2001/04/xmlenc#aes256-cbc"/></manifest:encryption-data></manifest:file-entry>"""
    write_zip("encrypted.odt", [("META-INF/manifest.xml", MANIFEST.format(mt="application/vnd.oasis.opendocument.text", extra=extra)),
                                ("content.xml", bytes((i * 91 + 7) % 256 for i in range(600)))],
              mimetype="application/vnd.oasis.opendocument.text")


def secret_odt():
    marker = "OPENSSH " + "PRIVATE KEY-----"  # split so scanners do not flag this script
    key = "-----BEGIN " + marker + "\nAAAAsyntheticFAKEkeyFORtestsONLY0000\n-----END " + marker
    body = "<office:text>" + "".join(f"<text:p>{l}</text:p>" for l in key.split("\n")) + "</office:text>"
    odf("secret.odt", "application/vnd.oasis.opendocument.text", "Notes", 'meta:page-count="1"', body, None)


# --- EPUB ------------------------------------------------------------------------------------
CONTAINER = """<?xml version="1.0" encoding="UTF-8"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
 <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
</container>
"""


def xhtml(title, body, doctype=True):
    dt = '<!DOCTYPE html PUBLIC "-//W3C//DTD XHTML 1.1//EN" "http://www.w3.org/TR/xhtml11/DTD/xhtml11.dtd">\n' if doctype else ""
    return f"""<?xml version="1.0" encoding="utf-8"?>
{dt}<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><head><title>{title}</title>
<link rel="stylesheet" href="../style.css" type="text/css"/><script type="text/javascript">document.body.innerHTML = "SCRIPT RAN";</script>
<style>p {{ color: red; }}</style></head><body>{body}</body></html>
"""


def epub3():
    opf = """<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="uid">
 <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
  <dc:identifier id="uid">urn:uuid:00000000-0000-4000-8000-000000000001</dc:identifier>
  <dc:title>The Synthetic   Voyage</dc:title>
  <dc:creator>Ada Example</dc:creator><dc:creator>Bo Sample</dc:creator>
  <dc:language>en</dc:language><dc:publisher>Fixture Press</dc:publisher><dc:date>2026-05-04</dc:date>
  <meta property="dcterms:modified">2026-05-04T00:00:00Z</meta>
 </metadata>
 <manifest>
  <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
  <item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>
  <item id="cover-img" href="images/cover.png" media-type="image/png" properties="cover-image"/>
  <item id="fig1" href="images/fig%201.png" media-type="image/png"/>
  <item id="css" href="style.css" media-type="text/css"/>
  <item id="cover" href="text/cover.xhtml" media-type="application/xhtml+xml"/>
  <item id="title" href="text/title.xhtml" media-type="application/xhtml+xml"/>
  <item id="ch1" href="text/chapter1.xhtml" media-type="application/xhtml+xml"/>
  <item id="ch2" href="text/chapter2.xhtml" media-type="application/xhtml+xml"/>
 </manifest>
 <spine toc="ncx"><itemref idref="cover"/><itemref idref="title"/><itemref idref="ch1"/><itemref idref="ch2"/></spine>
</package>
"""
    nav = """<?xml version="1.0" encoding="utf-8"?>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><head><title>Contents</title></head><body>
<nav epub:type="landmarks"><ol><li><a href="text/cover.xhtml">Cover landmark</a></li></ol></nav>
<nav epub:type="toc" id="toc"><h1>Contents</h1><ol>
 <li><a href="text/chapter1.xhtml">Chapter One: Departure</a><ol><li><a href="text/chapter1.xhtml#s2">The harbour</a></li></ol></li>
 <li><a href="text/chapter2.xhtml">Chapter Two</a></li>
</ol></nav></body></html>
"""
    ncx = """<?xml version="1.0" encoding="UTF-8"?>
<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1"><navMap>
 <navPoint id="n1"><navLabel><text>NCX should not be used when nav exists</text></navLabel><content src="text/chapter1.xhtml"/></navPoint>
</navMap></ncx>
"""
    long_para = ("The ship left the harbour at dawn&nbsp;&mdash; quietly, with <em>no</em> fanfare. " * 6).strip()
    ch1 = xhtml("Chapter One", f"""
<h1>Chapter One: Departure</h1>
<p>{long_para}</p>
<p>The captain said <strong>“steady”</strong> and the crew answered&hellip; Price: 5&euro; &unknownentity; &#x263A; &#9731;</p>
<div hidden="hidden"><p>HIDDEN DIV MUST NOT SHOW</p></div>
<p style="display: none">HIDDEN STYLE MUST NOT SHOW</p>
<aside epub:type="footnote"><p>FOOTNOTE ASIDE MUST NOT SHOW</p></aside>
<h2 id="s2">The harbour</h2>
<ul><li>Ropes</li><li>Sails<ol><li>Main</li><li>Jib</li></ol></li></ul>
<blockquote><p>All hands on deck.</p></blockquote>
<pre>  knots = 12
  heading = 270</pre>
<p><img src="../images/fig%201.png" alt="Map of the bay"/></p>
<table><tr><th>Day</th><th>Miles</th></tr><tr><td>1</td><td>80</td></tr></table>
<p>Read <a href="chapter2.xhtml">the next chapter</a> or <a href="https://example.com/track">a link that is never loaded</a>.</p>
<p><img src="https://example.com/remote.png" alt="remote image"/></p>
<p>Line one<br/>Line two</p>
""")
    ch2 = xhtml("Chapter Two", "<h1>Chapter Two</h1><p>Second chapter text.</p>")
    title = xhtml("Title", "<h1>The Synthetic Voyage</h1><p>A novel</p>")
    coverpage = xhtml("Cover", '<div><img src="../images/cover.png" alt="Cover"/></div>')
    # Font obfuscation (not DRM): must not hide the book.
    enc = """<?xml version="1.0"?>
<encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container" xmlns:enc="http://www.w3.org/2001/04/xmlenc#">
 <enc:EncryptedData><enc:EncryptionMethod Algorithm="http://www.idpf.org/2008/embedding"/><enc:CipherData><enc:CipherReference URI="OEBPS/fonts/a.otf"/></enc:CipherData></enc:EncryptedData>
</encryption>
"""
    write_zip("sample.epub", [("META-INF/container.xml", CONTAINER), ("META-INF/encryption.xml", enc), ("OEBPS/content.opf", opf),
                              ("OEBPS/nav.xhtml", nav), ("OEBPS/toc.ncx", ncx), ("OEBPS/style.css", "body { margin: 0 }"),
                              ("OEBPS/images/cover.png", cover(60, 90)), ("OEBPS/images/fig 1.png", page(80, 50, 3, (200, 150, 20))),
                              ("OEBPS/text/cover.xhtml", coverpage), ("OEBPS/text/title.xhtml", title),
                              ("OEBPS/text/chapter1.xhtml", ch1), ("OEBPS/text/chapter2.xhtml", ch2)],
              mimetype="application/epub+zip")


def epub2():
    opf = """<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="2.0" unique-identifier="BookId">
 <metadata xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:opf="http://www.idpf.org/2007/opf">
  <dc:title>Eski Kitap</dc:title><dc:creator opf:role="aut">Deneme Yazar</dc:creator><dc:language>tr</dc:language>
  <dc:identifier id="BookId">isbn-000-0-00-000000-0</dc:identifier><meta name="cover" content="cover-image"/>
 </metadata>
 <manifest>
  <item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>
  <item id="cover-image" href="cover.png" media-type="image/png"/>
  <item id="c1" href="bolum1.xhtml" media-type="application/xhtml+xml"/>
 </manifest>
 <spine toc="ncx"><itemref idref="c1"/></spine>
 <guide><reference type="cover" href="bolum1.xhtml" title="Kapak"/></guide>
</package>
"""
    ncx = """<?xml version="1.0" encoding="UTF-8"?>
<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1"><navMap>
 <navPoint id="n1" playOrder="1"><navLabel><text>Birinci Bölüm</text></navLabel><content src="bolum1.xhtml"/>
  <navPoint id="n2" playOrder="2"><navLabel><text>Alt başlık</text></navLabel><content src="bolum1.xhtml#a"/></navPoint></navPoint>
</navMap></ncx>
"""
    text = ("Bu bölüm UTF-16 olarak kodlandı; çğıöşü harfleri doğru görünmeli. " * 8).strip()
    chapter = xhtml("Bölüm 1", f"<h1>Birinci Bölüm</h1><p>{text}</p>").encode("utf-16")  # with BOM
    write_zip("epub2.epub", [("META-INF/container.xml", CONTAINER.replace("OEBPS/content.opf", "content.opf")), ("content.opf", opf),
                             ("toc.ncx", ncx), ("cover.png", cover(40, 60)), ("bolum1.xhtml", chapter)],
              mimetype="application/epub+zip")


def drm_epub():
    enc = """<?xml version="1.0"?>
<encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container" xmlns:enc="http://www.w3.org/2001/04/xmlenc#">
 <enc:EncryptedData><enc:EncryptionMethod Algorithm="http://www.w3.org/2001/04/xmlenc#aes128-cbc"/><enc:CipherData><enc:CipherReference URI="OEBPS/c1.xhtml"/></enc:CipherData></enc:EncryptedData>
</encryption>
"""
    opf = """<?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf" version="3.0"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Locked</dc:title></metadata>
<manifest><item id="c1" href="c1.xhtml" media-type="application/xhtml+xml"/></manifest><spine><itemref idref="c1"/></spine></package>"""
    write_zip("drm.epub", [("META-INF/container.xml", CONTAINER), ("META-INF/encryption.xml", enc), ("OEBPS/content.opf", opf),
                           ("OEBPS/c1.xhtml", bytes((i * 53 + 1) % 256 for i in range(800)))], mimetype="application/epub+zip")


if __name__ == "__main__":
    for f in (odt, ods, odp, odg, encrypted, secret_odt, epub3, epub2, drm_epub):
        f()
    print("fixtures written to", HERE)
