#!/usr/bin/env python3
"""Writes the synthetic MediaKit test fixtures. Run from anywhere:

    python3 -I Packages/DikizKit/Tests/MediaKitTests/Fixtures/make_fixtures.py

Needs Pillow, fontTools (+brotli), ImageMagick (`magick`, PSB only) and ffmpeg (audio/video).
Every file is generated from scratch here: no third-party media, no real secrets.
EXR fixtures are written by the tests themselves (COpenEXR writer), not by this script.
"""
import base64
import io
import os
import struct
import subprocess
import tempfile

from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = HERE


def path(*parts):
    p = os.path.join(OUT, *parts)
    os.makedirs(os.path.dirname(p), exist_ok=True)
    return p


def write(name, data, mode="wb"):
    with open(path(name), mode) as f:
        f.write(data)


def test_image(w=32, h=24, alpha=True):
    img = Image.new("RGBA", (w, h), (255, 255, 255, 0 if alpha else 255))
    d = ImageDraw.Draw(img)
    for x in range(w):
        for y in range(h):
            img.putpixel((x, y), (x * 255 // (w - 1), y * 255 // (h - 1), 128, 255 if (not alpha or x < w * 3 // 4) else 96))
    d.rectangle([2, 2, w // 3, h // 3], fill=(20, 20, 20, 255))
    d.ellipse([w // 2, h // 3, w - 3, h - 3], fill=(240, 200, 0, 255))
    return img


# ---------------------------------------------------------------- subtitles
def subtitles():
    write("subs/sample.srt", (
        "1\n00:00:01,000 --> 00:00:03,500\nMerhaba, <i>dünya</i>!\nİkinci satır.\n\n"
        "2\n00:00:04,000 --> 00:00:06,250 X1:10 X2:20\n<font color=\"#ff0000\">Kırmızı</font> &amp; mavi\n\n"
        "garbage block without times\n\n"
        "3\n01:00:00.000 --> 01:00:02.000\nNokta ile milisaniye\n"
    ).encode("utf-8"))
    write("subs/sample.vtt", (
        "WEBVTT - Dikiz test\n\nNOTE this is a comment\n\nSTYLE\n::cue { color: lime }\n\n"
        "intro\n00:01.000 --> 00:02.500 align:start\n<v Ayşe>Selam <b>Ali</b></v>\n\n"
        "00:00:03.000 --> 00:00:05.000\nİki\nsatır\n"
    ).encode("utf-8"))
    write("subs/sample.ass", (
        "[Script Info]\nTitle: Dikiz ASS\nScriptType: v4.00+\nPlayResX: 640\n\n"
        "[V4+ Styles]\nFormat: Name, Fontname, Fontsize\nStyle: Default,Arial,20\nStyle: Sign,Arial,18\n\n"
        "[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\n"
        "Dialogue: 0,0:00:02.00,0:00:04.00,Default,Mehmet,0,0,0,,{\\i1}Merhaba{\\i0}, nasılsın?\\NYeni satır\n"
        "Dialogue: 0,0:00:00.50,0:00:01.50,Sign,,0,0,0,,{\\pos(10,10)}Tabela, virgüllü, metin\n"
        "Comment: 0,0:00:05.00,0:00:06.00,Default,,0,0,0,,not shown\n"
        "Dialogue: broken line\n"
    ).encode("utf-8"))
    write("subs/sample.ssa", (
        "[Script Info]\nTitle: Dikiz SSA\nScriptType: v4.00\n\n[V4 Styles]\nFormat: Name, Fontname\nStyle: Default,Arial\n\n"
        "[Events]\nFormat: Marked, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\n"
        "Dialogue: Marked=0,0:00:01.00,0:00:02.00,Default,,0000,0000,0000,,Eski biçim\n"
    ).encode("utf-8"))
    write("subs/sample.sbv", (
        "0:00:00.500,0:00:02.000\nSubViewer satırı\n\n0:00:02.500,0:00:04.000\nİkinci\nsatır\n"
    ).encode("utf-8"))
    write("subs/cp1254.srt", (
        "1\n00:00:01,000 --> 00:00:02,000\nŞişli'de ığdır çığlığı\n"
    ).encode("cp1254"))


# ---------------------------------------------------------------- images
def qoi_encode(img):
    """Reference QOI encoder written from the spec (qoiformat.org)."""
    w, h = img.size
    px = list(img.convert("RGBA").getdata())
    out = bytearray(b"qoif" + struct.pack(">IIBB", w, h, 4, 0))
    index = [(0, 0, 0, 0)] * 64
    prev = (0, 0, 0, 255)
    run = 0
    for i, p in enumerate(px):
        if p == prev:
            run += 1
            if run == 62 or i == len(px) - 1:
                out.append(0xC0 | (run - 1)); run = 0
            continue
        if run:
            out.append(0xC0 | (run - 1)); run = 0
        h_ = (p[0] * 3 + p[1] * 5 + p[2] * 7 + p[3] * 11) % 64
        if index[h_] == p:
            out.append(h_)
        else:
            index[h_] = p
            if p[3] == prev[3]:
                dr, dg, db = (p[0] - prev[0] + 128) % 256 - 128, (p[1] - prev[1] + 128) % 256 - 128, (p[2] - prev[2] + 128) % 256 - 128
                dr_dg, db_dg = dr - dg, db - dg
                if -2 <= dr <= 1 and -2 <= dg <= 1 and -2 <= db <= 1:
                    out.append(0x40 | ((dr + 2) << 4) | ((dg + 2) << 2) | (db + 2))
                elif -32 <= dg <= 31 and -8 <= dr_dg <= 7 and -8 <= db_dg <= 7:
                    out += bytes([0x80 | (dg + 32), ((dr_dg + 8) << 4) | (db_dg + 8)])
                else:
                    out += bytes([0xFE, p[0], p[1], p[2]])
            else:
                out += bytes([0xFF, p[0], p[1], p[2], p[3]])
        prev = p
    out += b"\x00" * 7 + b"\x01"
    return bytes(out)


def images():
    img = test_image()
    write("images/sample.qoi", qoi_encode(img))
    img.convert("RGB").convert("P", palette=Image.ADAPTIVE, colors=64).save(path("images/sample8.pcx"))
    img.convert("RGB").save(path("images/sample24.pcx"))
    img.convert("1").save(path("images/mono.pcx"))
    img.convert("1").save(path("images/sample.xbm"))
    write("images/sample.xpm", (
        "/* XPM */\nstatic char * sample_xpm[] = {\n\"8 6 4 1\",\n\" \tc None\",\n\".\tc #FF0000\",\n\"+\tc navy\",\n\"@\tc #0F0\",\n"
        "\"........\",\n\".++++++.\",\n\".+@@@@+.\",\n\".+@  @+.\",\n\".++++++.\",\n\"........\"};\n"
    ).encode())
    # WBMP type 0: 12x5, 1 = white.
    rows = []
    for y in range(5):
        bits = "".join("1" if (x + y) % 3 else "0" for x in range(12)) + "0000"
        rows.append(int(bits[:8], 2).to_bytes(1, "big") + int(bits[8:16], 2).to_bytes(1, "big"))
    write("images/sample.wbmp", bytes([0, 0, 12, 5]) + b"".join(rows))
    frames = []
    for i in range(3):
        f = Image.new("RGBA", (24, 16), (255, 255, 255, 0))
        ImageDraw.Draw(f).rectangle([i * 6, 4, i * 6 + 8, 12], fill=(200, 30 * i, 60, 255))
        frames.append(f)
    frames[0].save(path("images/sample.apng"), format="PNG", save_all=True, append_images=frames[1:], duration=[100, 150, 200], loop=0)
    test_image(40, 30, alpha=False).save(path("images/psb_src.png"))
    subprocess.run(["magick", path("images/psb_src.png"), path("images/sample.psb")], check=True)
    os.remove(path("images/psb_src.png"))


def references():
    """Pixel references decoded by independent tools (Pillow, ImageMagick), compared exactly in the tests."""
    for name in ("sample.qoi", "sample8.pcx", "sample24.pcx", "mono.pcx"):
        Image.open(path("images/" + name)).convert("RGBA").save(path("images/ref/" + name + ".png"))
    # ImageMagick follows the X11 convention (set bit = black); Pillow inverts XBM.
    for name in ("sample.xbm", "sample.wbmp", "sample.xpm"):
        subprocess.run(["magick", path("images/" + name), "-depth", "8", "-define", "png:color-type=6", path("images/ref/" + name + ".png")], check=True)


# ---------------------------------------------------------------- EPS
EPS_PS = (b"%!PS-Adobe-3.0 EPSF-3.0\n%%BoundingBox: 0 0 64 48\n%%HiResBoundingBox: 0 0 64.5 48.25\n"
          b"%%Title: (Dikiz EPS)\n%%Creator: (make_fixtures.py)\n%%CreationDate: (2026-12-19)\n%%Pages: 1\n"
          b"%%LanguageLevel: 2\n%%EndComments\nnewpath 0 0 moveto 64 48 lineto stroke\nshowpage\n%%EOF\n")


def eps():
    tiff = io.BytesIO()
    test_image(32, 24, alpha=False).convert("RGB").save(tiff, format="TIFF")
    tiff = tiff.getvalue()
    ps_start = 30
    tiff_start = ps_start + len(EPS_PS)
    header = struct.pack("<4sIIIIIIH", b"\xC5\xD0\xD3\xC6", ps_start, len(EPS_PS), 0, 0, tiff_start, len(tiff), 0xFFFF)
    write("eps/dos_tiff.eps", header + EPS_PS + tiff)
    # EPSI: 16x8, 1 bit, 0 = white, 1 = black: a black 4-pixel bar on the left.
    lines = []
    for y in range(8):
        row = 0b1111000000000000 if y < 6 else 0
        lines.append("%% %04X" % row)
    epsi = (EPS_PS.split(b"%%EndComments\n")[0] + b"%%EndComments\n%%BeginPreview: 16 8 1 8\n"
            + "\n".join(lines).encode() + b"\n%%EndPreview\n" + EPS_PS.split(b"%%EndComments\n")[1])
    write("eps/epsi.epsi", epsi)
    # Photoshop EPS: 8BIM resource 1036 (thumbnail) = 28-byte header + JFIF.
    jpg = io.BytesIO()
    test_image(20, 15, alpha=False).convert("RGB").save(jpg, format="JPEG", quality=90)
    jpg = jpg.getvalue()
    thumb = struct.pack(">IIIIIIHH", 1, 20, 15, 60, 900, len(jpg), 24, 1) + jpg
    res = b"8BIM" + struct.pack(">H", 1036) + b"\x00\x00" + struct.pack(">I", len(thumb)) + thumb + (b"\x00" if len(thumb) % 2 else b"")
    hexed = res.hex().upper()
    hex_lines = "\n".join("% " + hexed[i:i + 64] for i in range(0, len(hexed), 64))
    ps = (b"%!PS-Adobe-3.0 EPSF-3.0\n%%Creator: Adobe Photoshop (synthetic)\n%%Title: photoshop.eps\n%%BoundingBox: 0 0 20 15\n"
          b"%%EndComments\n%BeginPhotoshop: " + str(len(res)).encode() + b"\n" + hex_lines.encode() + b"\n%EndPhotoshop\n%%EOF\n")
    write("eps/photoshop.eps", ps)
    write("eps/plain.ps", b"%!PS-Adobe-3.0\n%%Title: (Plain PostScript)\n%%Creator: (make_fixtures.py)\n%%Pages: 2\n%%EndComments\n"
          b"/Helvetica findfont 12 scalefont setfont 72 720 moveto (Dikiz) show showpage\n%%EOF\n")


# ---------------------------------------------------------------- fonts
def fonts():
    from fontTools.fontBuilder import FontBuilder
    from fontTools.pens.ttGlyphPen import TTGlyphPen

    def rect_glyph(rects):
        pen = TTGlyphPen(None)
        for (x0, y0, x1, y1) in rects:
            pen.moveTo((x0, y0)); pen.lineTo((x0, y1)); pen.lineTo((x1, y1)); pen.lineTo((x1, y0)); pen.closePath()
        return pen.glyph()

    order = [".notdef", "space", "A", "a", "B", "b", "zero", "one"]
    fb = FontBuilder(1000, isTTF=True)
    fb.setupGlyphOrder(order)
    fb.setupCharacterMap({0x20: "space", 0x41: "A", 0x61: "a", 0x42: "B", 0x62: "b", 0x30: "zero", 0x31: "one"})
    glyphs = {
        ".notdef": rect_glyph([(50, 0, 450, 700)]),
        "space": TTGlyphPen(None).glyph(),
        "A": rect_glyph([(50, 0, 150, 700), (450, 0, 550, 700), (50, 600, 550, 700), (50, 300, 550, 400)]),
        "a": rect_glyph([(50, 0, 450, 100), (350, 0, 450, 500), (50, 400, 450, 500), (50, 0, 150, 250), (50, 200, 450, 280)]),
        "B": rect_glyph([(50, 0, 150, 700), (50, 0, 500, 100), (50, 300, 500, 400), (50, 600, 500, 700), (450, 0, 550, 700)]),
        "b": rect_glyph([(50, 0, 150, 750), (50, 0, 450, 100), (50, 400, 450, 500), (350, 0, 450, 500)]),
        "zero": rect_glyph([(50, 0, 150, 700), (400, 0, 500, 700), (50, 0, 500, 100), (50, 600, 500, 700)]),
        "one": rect_glyph([(200, 0, 300, 700)]),
    }
    fb.setupGlyf(glyphs)
    fb.setupHorizontalMetrics({g: (600 if g != "space" else 300, 50) for g in order})
    fb.setupHorizontalHeader(ascent=800, descent=-200)
    fb.setupNameTable({"familyName": "Dikiz Test Sans", "styleName": "Regular", "uniqueFontIdentifier": "DikizTestSans-Regular",
                       "fullName": "Dikiz Test Sans Regular", "psName": "DikizTestSans-Regular", "version": "Version 1.000",
                       "designer": "Dikiz fixtures", "licenseDescription": "Public domain test font (synthetic)"})
    fb.setupOS2(sTypoAscender=800, usWinAscent=800, usWinDescent=200)
    fb.setupPost()
    fb.setupHead(unitsPerEm=1000)
    for flavor in ("woff", "woff2"):
        fb.font.flavor = flavor
        buf = io.BytesIO()
        fb.font.save(buf)
        write("fonts/sample." + flavor, buf.getvalue())


# ---------------------------------------------------------------- audio
def picture_block(png, mime="image/png", desc="Front cover", w=16, h=16):
    return (struct.pack(">I", 3) + struct.pack(">I", len(mime)) + mime.encode() + struct.pack(">I", len(desc.encode())) + desc.encode()
            + struct.pack(">IIII", w, h, 24, 0) + struct.pack(">I", len(png)) + png)


def audio():
    cover = io.BytesIO()
    test_image(16, 16, alpha=False).convert("RGB").save(cover, format="PNG")
    cover = cover.getvalue()
    with tempfile.TemporaryDirectory() as tmp:
        cov = os.path.join(tmp, "cover.png")
        with open(cov, "wb") as f:
            f.write(cover)
        sine = ["-f", "lavfi", "-i", "sine=frequency=440:duration=0.5:sample_rate=22050"]
        tags = ["-metadata", "title=Dikiz Sınaması", "-metadata", "artist=Synthetic", "-metadata", "album=Fixtures",
                "-metadata", "date=2026", "-metadata", "genre=Test"]
        ff = ["ffmpeg", "-hide_banner", "-loglevel", "error", "-y"]
        subprocess.run(ff + sine + ["-i", cov, "-map", "0:a", "-map", "1:v", "-c:a", "flac", "-c:v", "png",
                                    "-disposition:v", "attached_pic"] + tags + [path("audio/sample.flac")], check=True)
        subprocess.run(ff + sine + ["-c:a", "flac"] + tags[:4] + [path("audio/nocover.flac")], check=True)
        pic = base64.b64encode(picture_block(cover)).decode()
        subprocess.run(ff + sine + ["-ac", "2", "-c:a", "vorbis", "-strict", "-2"] + tags
                       + ["-metadata", "METADATA_BLOCK_PICTURE=" + pic, path("audio/sample.ogg")], check=True)
        subprocess.run(ff + ["-f", "lavfi", "-i", "sine=frequency=330:duration=0.5:sample_rate=48000", "-c:a", "libopus", "-b:a", "24k"]
                       + tags + ["-metadata", "METADATA_BLOCK_PICTURE=" + pic, path("audio/sample.opus")], check=True)


# ---------------------------------------------------------------- MIDI
def vlq(n):
    out = [n & 0x7F]
    n >>= 7
    while n:
        out.insert(0, (n & 0x7F) | 0x80)
        n >>= 7
    return bytes(out)


def track(events):
    body = b"".join(vlq(d) + e for d, e in events)
    return b"MTrk" + struct.pack(">I", len(body)) + body


def midi():
    meta = lambda t, d: bytes([0xFF, t]) + vlq(len(d)) + d
    t0 = track([(0, meta(0x03, b"Dikiz Song")), (0, meta(0x51, bytes([0x07, 0xA1, 0x20]))),  # 120 bpm
                (0, meta(0x58, bytes([3, 2, 24, 8]))), (0, meta(0x59, bytes([0xFF, 1]))),     # 3/4, D minor (1 flat)
                (960, meta(0x51, bytes([0x0F, 0x42, 0x40]))),                                  # 60 bpm after 2 beats
                (0, meta(0x2F, b""))])
    melody = [(0, meta(0x03, b"Piano")), (0, bytes([0xC0, 0]))]
    for i, key in enumerate([60, 62, 64, 65, 67]):
        melody.append((0 if i == 0 else 0, bytes([0x90, key, 100])))
        melody.append((240, bytes([key, 0])))  # running status note-on vel 0 = off
    melody.append((0, meta(0x2F, b"")))
    t1 = track(melody)
    t2 = track([(0, meta(0x03, b"Bass")), (0, bytes([0xC1, 33])), (0, bytes([0x91, 36, 90])), (960, bytes([0x81, 36, 0])),
                (0, bytes([0x99, 38, 120])), (120, bytes([0x89, 38, 0])), (0, bytes([0xF0, 3, 0x7E, 0x7F, 0xF7])),
                (0, bytes([0x91, 43, 80])),  # never switched off: ends at track end
                (480, meta(0x2F, b""))])
    smf = b"MThd" + struct.pack(">IHHH", 6, 1, 3, 480) + t0 + t1 + t2
    write("midi/sample.mid", smf)
    riff_body = b"RMID" + b"data" + struct.pack("<I", len(smf)) + smf + (b"\x00" if len(smf) % 2 else b"")
    write("midi/sample.rmi", b"RIFF" + struct.pack("<I", len(riff_body)) + riff_body)


# ---------------------------------------------------------------- Matroska
def matroska():
    ff = ["ffmpeg", "-hide_banner", "-loglevel", "error", "-y"]
    subprocess.run(ff + ["-f", "lavfi", "-i", "testsrc=size=64x48:rate=10:duration=0.5", "-f", "lavfi", "-i",
                         "sine=frequency=440:duration=0.5:sample_rate=48000", "-c:v", "libvpx-vp9", "-b:v", "40k",
                         "-c:a", "libopus", "-b:a", "16k", "-metadata", "title=Dikiz WebM", path("matroska/sample.webm")], check=True)
    with tempfile.TemporaryDirectory() as tmp:
        cov = os.path.join(tmp, "cover.png")
        test_image(16, 16, alpha=False).convert("RGB").save(cov)
        subprocess.run(ff + ["-f", "lavfi", "-i", "sine=frequency=220:duration=0.5:sample_rate=48000", "-c:a", "libopus", "-b:a", "16k",
                             "-metadata", "title=Dikiz MKA", "-metadata", "ARTIST=Synthetic",
                             "-attach", cov, "-metadata:s:t", "mimetype=image/png", "-metadata:s:t", "filename=cover.png",
                             path("matroska/sample.mka")], check=True)


if __name__ == "__main__":
    subtitles()
    images()
    references()
    eps()
    fonts()
    audio()
    midi()
    matroska()
    print("fixtures written to", OUT)
