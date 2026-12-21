#!/usr/bin/env python3
"""Writes desk-organizer.3mf, a made-up Bambu Studio style project: two build plates, three filaments.
argv: out.3mf [plate_1.png] [plate_2.png]"""
import math, sys, zipfile

out = sys.argv[1]
plate_pngs = sys.argv[2:]

def box(x0, y0, z0, x, y, z):
    v = [(0, 0, 0), (x, 0, 0), (x, y, 0), (0, y, 0), (0, 0, z), (x, 0, z), (x, y, z), (0, y, z)]
    v = [(a + x0, b + y0, c + z0) for a, b, c in v]
    t = [(0, 2, 1), (0, 3, 2), (4, 5, 6), (4, 6, 7), (0, 1, 5), (0, 5, 4), (1, 2, 6), (1, 6, 5), (2, 3, 7), (2, 7, 6), (3, 0, 4), (3, 4, 7)]
    return v, t

def tube(cx, cy, r_out, r_in, h, n=48):
    v, t = [], []
    for k in range(n):
        a = 2 * math.pi * k / n
        for r in (r_out, r_in):
            for z in (0, h):
                v.append((cx + r * math.cos(a), cy + r * math.sin(a), z))
    def idx(k, ring, top): return (k % n) * 4 + ring * 2 + top
    for k in range(n):
        o0, o1 = idx(k, 0, 0), idx(k + 1, 0, 0)
        O0, O1 = idx(k, 0, 1), idx(k + 1, 0, 1)
        i0, i1 = idx(k, 1, 0), idx(k + 1, 1, 0)
        I0, I1 = idx(k, 1, 1), idx(k + 1, 1, 1)
        t += [(o0, o1, O1), (o0, O1, O0)]          # outside face
        t += [(i0, I1, i1), (i0, I0, I1)]          # inside face
        t += [(O0, O1, I1), (O0, I1, I0)]          # rim on top
        t += [(o0, i1, o1), (o0, i0, i1)]          # rim underneath
    return v, t

def merge(*parts):
    v, t = [], []
    for pv, pt in parts:
        base = len(v)
        v += pv
        t += [(a + base, b + base, c + base) for a, b, c in pt]
    return v, t

def mesh_object(oid, name, mesh):
    v, t = mesh
    s = [f'<object id="{oid}" name="{name}" type="model"><mesh><vertices>']
    s += [f'<vertex x="{x:.3f}" y="{y:.3f}" z="{z:.3f}"/>' for x, y, z in v]
    s.append("</vertices><triangles>")
    s += [f'<triangle v1="{a}" v2="{b}" v3="{c}"/>' for a, b, c in t]
    s.append("</triangles></mesh></object>")
    return "".join(s)

def model(objects, build, metadata=""):
    return ('<?xml version="1.0" encoding="UTF-8"?>\n<model unit="millimeter" xml:lang="en-US" '
            'xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02" '
            'xmlns:p="http://schemas.microsoft.com/3dmanufacturing/production/2015/06">'
            f'{metadata}<resources>{objects}</resources><build>{build}</build></model>')

# plate 1: compartment tray; plate 2: pen cup and phone stand
tray = merge(box(0, 0, 0, 160, 90, 3),
             box(0, 0, 3, 160, 3, 28), box(0, 87, 3, 160, 3, 28), box(0, 3, 3, 3, 84, 28), box(157, 3, 3, 3, 84, 28),
             box(60, 3, 3, 2.5, 84, 24), box(110, 3, 3, 2.5, 84, 24), box(62.5, 44, 3, 47.5, 2.5, 20))
cup = tube(0, 0, 22, 19.5, 95)
cup_base = box(-19.5, -19.5, 0, 39, 39, 3)
stand = merge(box(0, 0, 0, 70, 60, 4), box(0, 40, 4, 70, 4, 55), box(0, 6, 4, 70, 8, 10))

objects_files = {
    "3D/Objects/object_1.model": model(mesh_object(1, "tray", tray), ""),
    "3D/Objects/object_2.model": model(mesh_object(1, "cup", cup) + mesh_object(2, "cup base", cup_base), ""),
    "3D/Objects/object_3.model": model(mesh_object(1, "stand", stand), ""),
}
main_objects = """
<object id="11" type="model"><components><component p:path="/3D/Objects/object_1.model" objectid="1" transform="1 0 0 0 1 0 0 0 1 0 0 0"/></components></object>
<object id="12" type="model"><components>
  <component p:path="/3D/Objects/object_2.model" objectid="1" transform="1 0 0 0 1 0 0 0 1 0 0 0"/>
  <component p:path="/3D/Objects/object_2.model" objectid="2" transform="1 0 0 0 1 0 0 0 1 0 0 0"/>
</components></object>
<object id="13" type="model"><components><component p:path="/3D/Objects/object_3.model" objectid="1" transform="1 0 0 0 1 0 0 0 1 0 0 0"/></components></object>
"""
build = ('<item objectid="11" transform="1 0 0 0 1 0 0 0 1 48 83 0" printable="1"/>'
         '<item objectid="12" transform="1 0 0 0 1 0 0 0 1 400 128 0" printable="1"/>'
         '<item objectid="13" transform="1 0 0 0 1 0 0 0 1 440 60 0" printable="1"/>')
main = model(main_objects, build, '<metadata name="Application">BambuStudio-02.04.00.70</metadata><metadata name="Title">Desk organizer</metadata><metadata name="Designer">Example</metadata>')
settings = """<?xml version="1.0" encoding="UTF-8"?>
<config>
  <object id="11"><metadata key="name" value="Tray"/><metadata key="extruder" value="1"/><part id="1" subtype="normal_part"><metadata key="name" value="tray"/></part></object>
  <object id="12"><metadata key="name" value="Pen cup"/><metadata key="extruder" value="2"/>
    <part id="1" subtype="normal_part"><metadata key="name" value="cup"/></part>
    <part id="2" subtype="normal_part"><metadata key="name" value="cup base"/><metadata key="extruder" value="3"/></part></object>
  <object id="13"><metadata key="name" value="Phone stand"/><metadata key="extruder" value="3"/><part id="1" subtype="normal_part"><metadata key="name" value="stand"/></part></object>
  <plate><metadata key="plater_id" value="1"/><metadata key="plater_name" value="Tray"/>
    <model_instance><metadata key="object_id" value="11"/><metadata key="instance_id" value="0"/></model_instance></plate>
  <plate><metadata key="plater_id" value="2"/><metadata key="plater_name" value="Cup and stand"/>
    <model_instance><metadata key="object_id" value="12"/><metadata key="instance_id" value="0"/></model_instance>
    <model_instance><metadata key="object_id" value="13"/><metadata key="instance_id" value="0"/></model_instance></plate>
</config>
"""
project = ('{"printer_model": "Bambu Lab X1 Carbon", "printable_area": ["0x0", "256x0", "256x256", "0x256"], "layer_height": "0.2", '
           '"filament_colour": ["#2E7D5B", "#F2F0EB", "#E8833A"], "filament_type": ["PLA", "PLA", "PETG"], "nozzle_diameter": ["0.4"]}')
rels = ('<?xml version="1.0" encoding="UTF-8"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Target="/3D/3dmodel.model" Id="rel-1" Type="http://schemas.microsoft.com/3dmanufacturing/2013/01/3dmodel"/></Relationships>')
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
    z.writestr("[Content_Types].xml", '<?xml version="1.0" encoding="UTF-8"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="model" ContentType="application/vnd.ms-package.3dmanufacturing-3dmodel+xml"/><Default Extension="png" ContentType="image/png"/></Types>')
    z.writestr("_rels/.rels", rels)
    z.writestr("3D/3dmodel.model", main)
    for name, text in objects_files.items():
        z.writestr(name, text)
    z.writestr("Metadata/model_settings.config", settings)
    z.writestr("Metadata/project_settings.config", project)
    for i, p in enumerate(plate_pngs, start=1):
        z.write(p, f"Metadata/plate_{i}.png", compress_type=zipfile.ZIP_STORED)
print("ok", out)
