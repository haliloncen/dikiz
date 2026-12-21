#!/usr/bin/env python3 -I
"""Generates the synthetic notebook.ipynb and page.mhtml fixtures (no external inputs).
Run from this folder: python3 -I generate.py"""
import base64, json, struct, zlib

def png(w, h, pixel):
    raw = b"".join(b"\x00" + b"".join(bytes(pixel(x, y)) for x in range(w)) for y in range(h))
    def chunk(t, d):
        c = struct.pack(">I", len(d)) + t + d
        return c + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + \
        chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")

chart = png(48, 32, lambda x, y: (40, 110, 220) if y > 32 - (x % 16) * 2 else (250, 250, 250))
dot = png(8, 8, lambda x, y: (220, 60, 60) if (x - 4) ** 2 + (y - 4) ** 2 < 10 else (255, 255, 255))
b64 = base64.b64encode(chart).decode()

nb = {
    "nbformat": 4, "nbformat_minor": 5,
    "metadata": {"kernelspec": {"display_name": "Python 3", "language": "python", "name": "python3"},
                 "language_info": {"name": "python"}},
    "cells": [
        {"cell_type": "markdown", "metadata": {}, "id": "m1",
         "source": ["# Sentetik defter\n", "\n", "Formül: $a^2 + b^2 = c^2$ ve ek: ![nokta](attachment:dot.png)\n"],
         "attachments": {"dot.png": {"image/png": base64.b64encode(dot).decode()}}},
        {"cell_type": "code", "execution_count": 1, "metadata": {}, "id": "c1",
         "source": ["import math\n", "print('merhaba', math.pi)"],
         "outputs": [{"output_type": "stream", "name": "stdout", "text": ["merhaba 3.141592653589793\n"]}]},
        {"cell_type": "code", "execution_count": 2, "metadata": {}, "id": "c2",
         "source": "plot()",
         "outputs": [{"output_type": "display_data", "metadata": {},
                      "data": {"image/png": b64, "text/plain": ["<Figure size 48x32>"]}}]},
        {"cell_type": "code", "execution_count": 3, "metadata": {}, "id": "c3",
         "source": "df",
         "outputs": [{"output_type": "execute_result", "execution_count": 3, "metadata": {},
                      "data": {"text/html": ["<style scoped>.x{color:red}</style>",
                                             "<table border=\"1\" class=\"dataframe\" onclick=\"alert(1)\"><thead><tr><th></th><th>a</th></tr></thead>",
                                             "<tbody><tr><th>0</th><td>1</td></tr></tbody></table><script>alert(2)</script>"],
                               "text/plain": ["   a\n0  1"]}}]},
        {"cell_type": "code", "execution_count": 4, "metadata": {}, "id": "c4",
         "source": "1/0",
         "outputs": [{"output_type": "error", "ename": "ZeroDivisionError", "evalue": "division by zero",
                      "traceback": ["\u001b[0;31m---------------------------------------------------------------------------\u001b[0m",
                                    "\u001b[0;31mZeroDivisionError\u001b[0m: division by zero"]}]},
        {"cell_type": "code", "execution_count": 5, "metadata": {}, "id": "c5",
         "source": "sympy_expr",
         "outputs": [{"output_type": "execute_result", "execution_count": 5, "metadata": {},
                      "data": {"text/latex": ["$\\frac{x}{2}$"], "text/plain": ["x/2"]}}]},
        {"cell_type": "raw", "metadata": {}, "id": "r1", "source": "raw cell text"},
    ],
}
with open("notebook.ipynb", "w", encoding="utf-8") as f:
    json.dump(nb, f, ensure_ascii=False, indent=1)
    f.write("\n")

boundary = "----MultipartBoundary--dikizTest----"
html = """<!DOCTYPE html>
<html><head><meta charset="utf-8"><title>Sentetik Web Arşivi</title>
<link rel="stylesheet" href="https://example.com/style.css">
<script>document.title = "hacked"</script>
<base href="https://evil.example/">
</head><body onload="alert(1)">
<h1 style="background:url(https://example.com/bg.png)">Web arşivi başlığı</h1>
<p>İlk paragraf: kaydedilmiş bir sayfanın metni.</p>
<p><img src="https://example.com/chart.png" alt="grafik"> <img src="cid:dot@mhtml.test" alt="nokta"></p>
<p><a href="javascript:alert(3)">kötü bağlantı</a> <a href="https://example.com/next">iyi bağlantı</a></p>
<iframe src="cid:frame@mhtml.test"></iframe>
<svg width="20" height="20"><script>alert(4)</script><circle cx="10" cy="10" r="8" fill="green"/></svg>
</body></html>
"""
css = "body{font-family:Georgia,serif;color:#222}\nh1{border-bottom:2px solid #36c}\n.missing{background:url(missing.png)}\n"
parts = [
    ("text/html", "quoted-printable", "https://example.com/page.html", None,
     html.encode("utf-8")),
    ("text/css", "quoted-printable", "https://example.com/style.css", None, css.encode()),
    ("image/png", "base64", "https://example.com/chart.png", None, chart),
    ("image/png", "base64", "https://example.com/bg.png", None, dot),
    ("image/png", "base64", None, "<dot@mhtml.test>", dot),
    ("text/html", "quoted-printable", None, "<frame@mhtml.test>", b"<p>frame</p>"),
]

def qp(data):
    out, line = [], ""
    for byte in data:
        ch = chr(byte)
        if byte == 10:
            out.append(line); line = ""; continue
        enc = ch if (33 <= byte <= 126 and ch != "=") or ch == " " else "=%02X" % byte
        if len(line) + len(enc) > 74:
            out.append(line + "="); line = ""
        line += enc
    out.append(line)
    return "\r\n".join(out)

lines = ["From: <Saved by Blink>", "Snapshot-Content-Location: https://example.com/page.html",
         "Subject: =?utf-8?Q?Sentetik_Web_Ar=C5=9Fivi?=", "Date: Fri, 19 Dec 2026 05:00:00 +0300",
         "MIME-Version: 1.0", "Content-Type: multipart/related;",
         '\ttype="text/html";', '\tboundary="%s"' % boundary, "", ""]
for ctype, enc, loc, cid, data in parts:
    lines.append("--" + boundary)
    lines.append("Content-Type: " + ctype + ("; charset=utf-8" if ctype.startswith("text/") else ""))
    if cid: lines.append("Content-ID: " + cid)
    lines.append("Content-Transfer-Encoding: " + enc)
    if loc: lines.append("Content-Location: " + loc)
    lines.append("")
    if enc == "base64":
        b = base64.b64encode(data).decode()
        lines.extend(b[i:i + 76] for i in range(0, len(b), 76))
    else:
        lines.append(qp(data))
    lines.append("")
lines.append("--" + boundary + "--")
lines.append("")
with open("page.mhtml", "w", encoding="ascii", newline="") as f:
    f.write("\r\n".join(lines))
print("ok", len(json.dumps(nb)), len("\r\n".join(lines)))
