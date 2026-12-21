#!/usr/bin/env python3
"""Creates the sample files shown in the site screenshots; every file is fictional and contains no personal data."""
import io, json, os, struct, sys, zipfile, zlib, datetime

out = sys.argv[1]
os.makedirs(out, exist_ok=True)

def w(name, text):
    with open(os.path.join(out, name), "w", encoding="utf-8") as f:
        f.write(text)

# Sample 1 - Markdown: front matter, callout, wikilink, table.
w("kas-dive-trip.md", """---
title: Kaş dive trip
date: 2026-09-14
tags: [diving, travel, turkey]
location: Kaş, Antalya
buddy: Deniz
---

# Kaş dive trip

Three days of diving along the Lycian coast. Water 26 °C, visibility over 25 m.

> [!tip] Bring a 5 mm suit
> The thermocline at the *Canyon* sits around 30 m and the water is noticeably colder below it.

See [[Dive log 2026]] for the full profiles and [[Gear checklist]] before packing.

## Dives

| Day | Site | Max depth | Time | Notes |
|---|---|---:|---:|---|
| 1 | Canyon | 32 m | 48 min | Swim-through, groupers |
| 2 | Flying Fish wreck | 24 m | 52 min | Plane wreck at 22 m |
| 2 | Limanağzı | 18 m | 61 min | Octopus in the reef |
| 3 | Fener | 28 m | 45 min | Strong current, drift dive |

## To do

- [x] Book the boat for Saturday
- [x] Service the regulator
- [ ] Upload photos to the shared album
""")

# Sample 2 - GDScript source.
w("player.gd", '''extends CharacterBody2D
## Player controller: run, jump and a short dash.

signal health_changed(value: int)

const SPEED := 220.0
const JUMP_VELOCITY := -420.0
const DASH_SPEED := 600.0

@export var max_health: int = 5
@onready var sprite: AnimatedSprite2D = $AnimatedSprite2D

var health := max_health
var _dashing := false
var gravity: float = ProjectSettings.get_setting("physics/2d/default_gravity")


func _physics_process(delta: float) -> void:
	if not is_on_floor():
		velocity.y += gravity * delta

	if Input.is_action_just_pressed("jump") and is_on_floor():
		velocity.y = JUMP_VELOCITY

	var direction := Input.get_axis("move_left", "move_right")
	if _dashing:
		velocity.x = DASH_SPEED * sign(velocity.x)
	elif direction:
		velocity.x = direction * SPEED
		sprite.flip_h = direction < 0
	else:
		velocity.x = move_toward(velocity.x, 0, SPEED)

	sprite.play("run" if direction else "idle")
	move_and_slide()


func take_damage(amount: int) -> void:
	health = max(health - amount, 0)
	health_changed.emit(health)
	if health == 0:
		queue_free()
''')

# Sample 3 - Swift source.
w("ThumbnailCache.swift", '''import Foundation

/// A small in-memory cache for rendered thumbnails, evicted by cost.
actor ThumbnailCache {
    private var store: [URL: Entry] = [:]
    private let limit: Int
    private var used = 0

    struct Entry { let image: Data; let cost: Int; var lastUse: Date }

    init(limitBytes: Int = 64 << 20) { limit = limitBytes }

    func image(for url: URL) -> Data? {
        guard var entry = store[url] else { return nil }
        entry.lastUse = .now
        store[url] = entry
        return entry.image
    }

    func insert(_ image: Data, for url: URL) {
        store[url] = Entry(image: image, cost: image.count, lastUse: .now)
        used += image.count
        while used > limit, let oldest = store.min(by: { $0.value.lastUse < $1.value.lastUse }) {
            used -= oldest.value.cost
            store[oldest.key] = nil
        }
    }
}
''')

# Sample 4 - CSV table.
rows = ["order_id,date,customer,country,items,total_eur,status"]
names = [("Ada Lovelace", "GB"), ("Grace Hopper", "US"), ("Cahit Arf", "TR"), ("Emmy Noether", "DE"), ("Alan Turing", "GB"),
         ("Marie Curie", "FR"), ("Niels Bohr", "DK"), ("Hedy Lamarr", "AT"), ("Katherine Johnson", "US"), ("Feza Gürsey", "TR"),
         ("Rosalind Franklin", "GB"), ("Enrico Fermi", "IT"), ("Lise Meitner", "SE"), ("Aziz Sancar", "TR"), ("Ada Yonath", "IL"),
         ("Srinivasa Ramanujan", "IN"), ("Dorothy Hodgkin", "GB"), ("Max Planck", "DE"), ("Chien-Shiung Wu", "US"), ("Mileva Marić", "RS")]
statuses = ["shipped", "delivered", "processing", "delivered", "shipped", "refunded", "delivered"]
for i, (n, c) in enumerate(names):
    d = datetime.date(2026, 11, 2) + datetime.timedelta(days=i)
    items = (i * 7) % 5 + 1
    total = round(items * (12.5 + (i * 37) % 60) + 0.99, 2)
    rows.append(f"A-{10421 + i},{d.isoformat()},{n},{c},{items},{total:.2f},{statuses[i % len(statuses)]}")
w("orders.csv", "\n".join(rows) + "\n")

# Sample 5 - zip archive holding a small exported static site.
files = {
    "site-export/index.html": "<!doctype html><title>Home</title>" + "<p>Hello</p>" * 400,
    "site-export/about/index.html": "<!doctype html><title>About</title>" + "<p>About us</p>" * 300,
    "site-export/blog/index.html": "<!doctype html><title>Blog</title>" + "<li>post</li>" * 500,
    "site-export/blog/2026-11-first-post/index.html": "<!doctype html>" + "<p>First post</p>" * 900,
    "site-export/blog/2026-12-quick-look/index.html": "<!doctype html>" + "<p>Quick Look</p>" * 1200,
    "site-export/assets/css/site.css": "body{margin:0}\n" * 800,
    "site-export/assets/js/menu.js": "export function toggle(){}\n" * 300,
    "site-export/assets/fonts/inter.woff2": bytes(range(256)) * 180,
    "site-export/assets/img/hero.jpg": bytes((i * 31) % 256 for i in range(186_000)),
    "site-export/assets/img/logo.svg": "<svg xmlns='http://www.w3.org/2000/svg'/>",
    "site-export/robots.txt": "User-agent: *\nAllow: /\n",
    "site-export/sitemap.xml": "<urlset>" + "<url><loc>https://example.com/</loc></url>" * 40 + "</urlset>",
    "site-export/404.html": "<!doctype html><title>Not found</title>",
}
with zipfile.ZipFile(os.path.join(out, "site-export.zip"), "w", zipfile.ZIP_DEFLATED) as z:
    for name, data in files.items():
        info = zipfile.ZipInfo(name, date_time=(2026, 12, 18, 21, 40, 0))
        info.compress_type = zipfile.ZIP_DEFLATED
        z.writestr(info, data if isinstance(data, bytes) else data.encode())

# Sample 6 - draw.io architecture diagram.
cells = []
def box(i, label, x, y, w_, h, fill, stroke):
    cells.append(f'<mxCell id="{i}" value="{label}" style="rounded=1;whiteSpace=wrap;html=1;fillColor={fill};strokeColor={stroke};fontSize=13;" vertex="1" parent="1"><mxGeometry x="{x}" y="{y}" width="{w_}" height="{h}" as="geometry"/></mxCell>')
def edge(i, s, t, label=""):
    cells.append(f'<mxCell id="{i}" value="{label}" style="edgeStyle=orthogonalEdgeStyle;rounded=0;html=1;endArrow=block;strokeColor=#6c8ebf;fontSize=11;" edge="1" parent="1" source="{s}" target="{t}"><mxGeometry relative="1" as="geometry"/></mxCell>')
box("u", "Browser", 40, 150, 120, 56, "#f5f5f5", "#666666")
box("cdn", "CDN", 220, 150, 120, 56, "#dae8fc", "#6c8ebf")
box("lb", "Load balancer", 400, 150, 140, 56, "#dae8fc", "#6c8ebf")
box("api1", "API (pod 1)", 610, 70, 140, 56, "#d5e8d4", "#82b366")
box("api2", "API (pod 2)", 610, 230, 140, 56, "#d5e8d4", "#82b366")
box("q", "Job queue", 820, 70, 130, 56, "#fff2cc", "#d6b656")
box("db", "PostgreSQL", 820, 230, 130, 56, "#f8cecc", "#b85450")
box("w", "Worker", 1010, 70, 120, 56, "#e1d5e7", "#9673a6")
edge("e1", "u", "cdn", "HTTPS")
edge("e2", "cdn", "lb")
edge("e3", "lb", "api1")
edge("e4", "lb", "api2")
edge("e5", "api1", "q", "enqueue")
edge("e6", "api2", "db", "SQL")
edge("e7", "q", "w")
edge("e8", "api1", "db")
model = '<mxGraphModel dx="1200" dy="600" grid="1" gridSize="10"><root><mxCell id="0"/><mxCell id="1" parent="0"/>' + "".join(cells) + "</root></mxGraphModel>"
w("architecture.drawio", f'<mxfile host="app.diagrams.net"><diagram id="a1" name="Production">{model}</diagram></mxfile>\n')

# Sample 7 - project folder for the folder preview.
proj = os.path.join(out, "Projects")
for sub, entries in {
    "dikiz": {"README.md": 2400, "Package.swift": 5100, "project.yml": 1800},
    "kozmik-kimya": {"project.godot": 3300, "export_presets.cfg": 7200},
    "homelab": {"values.yaml": 4100, "Makefile": 900},
    "": {"notes.md": 1200, "budget-2027.numbers": 182_000, "dive-log.csv": 9_800, "cover.png": 412_000, "talk.key": 2_300_000},
}.items():
    d = os.path.join(proj, sub) if sub else proj
    os.makedirs(d, exist_ok=True)
    for name, size in entries.items():
        p = os.path.join(d, name)
        if name == "talk.key":
            # Keynote documents are bundles (directories) on macOS; a flat file ending in .key would be typed as a key file
            p = os.path.join(d, "talk.pdf")
        with open(p, "wb") as f:
            f.write(b"x" * size)

# Sample 8 - EPUB of a public-domain text: The Time Machine by H. G. Wells (1895).
def png(width, height, pixel):
    raw = b"".join(b"\x00" + b"".join(pixel(x, y) for x in range(width)) for y in range(height))
    def chunk(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")
def cover_pixel(x, y):
    # cover art: dark sky gradient and a pale sun
    t = y / 900
    r, g, b = int(20 + 40 * t), int(24 + 30 * t), int(60 + 70 * t)
    dx, dy = x - 300, y - 360
    if dx * dx + dy * dy < 150 * 150:
        r, g, b = 236, 200, 120
    if y > 700:
        r, g, b = 30, 26, 22
    return bytes((r, g, b))
cover = png(600, 900, cover_pixel)
chapter = """<?xml version="1.0" encoding="utf-8"?>
<html xmlns="http://www.w3.org/1999/xhtml"><head><title>I. Introduction</title></head><body>
<h1>I. Introduction</h1>
<p>The Time Traveller (for so it will be convenient to speak of him) was expounding a recondite matter to us. His grey eyes shone and twinkled, and his usually pale face was flushed and animated. The fire burned brightly, and the soft radiance of the incandescent lights in the lilies of silver caught the bubbles that flashed and passed in our glasses.</p>
<p>Our chairs, being his patents, embraced and caressed us rather than submitted to be sat upon, and there was that luxurious after-dinner atmosphere when thought roams gracefully free of the trammels of precision.</p>
</body></html>"""
opf = """<?xml version="1.0" encoding="utf-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">
<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
<dc:identifier id="id">urn:uuid:7c1f0d3e-2a43-4c1e-9f6e-35b8a1f0c001</dc:identifier>
<dc:title>The Time Machine</dc:title><dc:creator>H. G. Wells</dc:creator><dc:language>en</dc:language>
<dc:date>1895</dc:date><dc:publisher>Public domain</dc:publisher>
<meta property="dcterms:modified">2026-12-19T00:00:00Z</meta><meta name="cover" content="cover"/>
</metadata>
<manifest>
<item id="cover" href="cover.png" media-type="image/png" properties="cover-image"/>
<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
<item id="c1" href="chapter1.xhtml" media-type="application/xhtml+xml"/>
</manifest>
<spine><itemref idref="c1"/></spine>
</package>"""
nav = """<?xml version="1.0" encoding="utf-8"?>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><head><title>Contents</title></head><body>
<nav epub:type="toc"><ol><li><a href="chapter1.xhtml">I. Introduction</a></li></ol></nav></body></html>"""
with zipfile.ZipFile(os.path.join(out, "the-time-machine.epub"), "w") as z:
    z.writestr(zipfile.ZipInfo("mimetype"), "application/epub+zip", compress_type=zipfile.ZIP_STORED)
    z.writestr("META-INF/container.xml", '<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>', compress_type=zipfile.ZIP_DEFLATED)
    z.writestr("OEBPS/content.opf", opf, compress_type=zipfile.ZIP_DEFLATED)
    z.writestr("OEBPS/nav.xhtml", nav, compress_type=zipfile.ZIP_DEFLATED)
    z.writestr("OEBPS/chapter1.xhtml", chapter, compress_type=zipfile.ZIP_DEFLATED)
    z.writestr("OEBPS/cover.png", cover, compress_type=zipfile.ZIP_STORED)

# Sample 9 - inputs for the thumbnail sheet: Python script, Kubernetes manifest, Dockerfile, G-code.
w("fetch_tides.py", '''"""Fetch tide tables and print the next low tide."""
from dataclasses import dataclass
from datetime import datetime, timedelta


@dataclass
class Tide:
    time: datetime
    height_m: float


def next_low(tides: list[Tide], now: datetime) -> Tide | None:
    upcoming = [t for t in tides if t.time > now]
    lows = [t for a, t, b in zip(upcoming, upcoming[1:], upcoming[2:])
            if t.height_m < a.height_m and t.height_m < b.height_m]
    return lows[0] if lows else None


if __name__ == "__main__":
    start = datetime(2026, 12, 19, 6, 0)
    table = [Tide(start + timedelta(hours=h), 1.2 + 0.8 * ((h % 12) - 6) ** 2 / 36) for h in range(48)]
    print(next_low(table, start))
''')
w("deployment.yaml", '''apiVersion: apps/v1
kind: Deployment
metadata:
  name: web
  labels:
    app: web
spec:
  replicas: 3
  selector:
    matchLabels:
      app: web
  template:
    metadata:
      labels:
        app: web
    spec:
      containers:
        - name: web
          image: ghcr.io/example/web:1.4.2
          ports:
            - containerPort: 8080
          resources:
            limits:
              memory: 256Mi
              cpu: 500m
''')
w("Dockerfile", '''FROM swift:6.0 AS build
WORKDIR /src
COPY Package.swift Package.resolved ./
RUN swift package resolve
COPY Sources ./Sources
RUN swift build -c release --static-swift-stdlib

FROM ubuntu:24.04
RUN useradd --system app
COPY --from=build /src/.build/release/server /usr/local/bin/server
USER app
EXPOSE 8080
ENTRYPOINT ["server"]
''')
# G-code: slicer header followed by several layers of a rounded rectangle with infill.
import math
g = ["; generated by an example slicer", "; estimated printing time (normal mode) = 42m 10s", "; filament used [g] = 11.82",
     "; layer_height = 0.2", "; filament_type = PLA", "G28", "G90", "M83", "M104 S210", "M140 S60", "G1 Z0.2 F3000"]
for layer in range(30):
    z = 0.2 + layer * 0.2
    g.append(f";LAYER:{layer}")
    g.append(f"G1 Z{z:.2f} F3000")
    r = 30 - layer * 0.3
    pts = []
    for k in range(0, 361, 6):
        a = math.radians(k)
        pts.append((100 + r * 1.6 * math.cos(a), 100 + r * math.sin(a)))
    g.append(f"G0 X{pts[0][0]:.2f} Y{pts[0][1]:.2f}")
    g.append(";TYPE:WALL-OUTER")
    for x, y in pts[1:]:
        g.append(f"G1 X{x:.2f} Y{y:.2f} E0.05")
    g.append(";TYPE:FILL")
    for i in range(-int(r * 1.4), int(r * 1.4), 4):
        x0 = 100 + i
        h = r * math.sqrt(max(0.0, 1 - (i / (r * 1.6)) ** 2)) * 0.9
        g.append(f"G0 X{x0:.2f} Y{100 - h:.2f}")
        g.append(f"G1 X{x0 + (2 if layer % 2 else -2):.2f} Y{100 + h:.2f} E0.04")
g.append("M104 S0")
g.append("M140 S0")
w("vase.gcode", "\n".join(g) + "\n")

# Sample 10 - extra text formats for the Finder grid screenshot.
w('config.toml', '[server]\nhost = "0.0.0.0"\nport = 8080\nread_timeout = "15s"\n\n[database]\nurl = "postgres://db.internal:5432/app"\npool_size = 20\n\n[cache]\nbackend = "redis"\nttl_seconds = 300\n\n[features]\nthumbnails = true\npreviews = true\n')
w('main.go', 'package main\n\nimport (\n\t"fmt"\n\t"net/http"\n\t"os"\n)\n\nfunc health(w http.ResponseWriter, _ *http.Request) {\n\tw.WriteHeader(http.StatusOK)\n\tfmt.Fprintln(w, "ok")\n}\n\nfunc main() {\n\tport := os.Getenv("PORT")\n\tif port == "" {\n\t\tport = "8080"\n\t}\n\thttp.HandleFunc("/healthz", health)\n\tfmt.Println("listening on :" + port)\n\tif err := http.ListenAndServe(":"+port, nil); err != nil {\n\t\tos.Exit(1)\n\t}\n}\n')
w('main.tf', 'terraform {\n  required_providers {\n    hcloud = { source = "hetznercloud/hcloud" }\n  }\n}\n\nresource "hcloud_server" "web" {\n  name        = "web-1"\n  image       = "ubuntu-24.04"\n  server_type = "cx22"\n  location    = "fsn1"\n  labels = {\n    role = "web"\n  }\n}\n\noutput "ip" {\n  value = hcloud_server.web.ipv4_address\n}\n')
w('level_1.tscn', '[gd_scene load_steps=4 format=3 uid="uid://b8k2m3level1"]\n\n[ext_resource type="Script" path="res://player.gd" id="1"]\n[ext_resource type="PackedScene" path="res://coin.tscn" id="2"]\n\n[node name="Level1" type="Node2D"]\n\n[node name="TileMap" type="TileMap" parent="."]\n\n[node name="Player" type="CharacterBody2D" parent="."]\nscript = ExtResource("1")\n\n[node name="Sprite" type="AnimatedSprite2D" parent="Player"]\n\n[node name="Camera" type="Camera2D" parent="Player"]\n\n[node name="Coins" type="Node2D" parent="."]\n\n[node name="Coin1" parent="Coins" instance=ExtResource("2")]\n\n[node name="Coin2" parent="Coins" instance=ExtResource("2")]\n\n[node name="HUD" type="CanvasLayer" parent="."]\n\n[node name="Score" type="Label" parent="HUD"]\n')
print("ok", out)
