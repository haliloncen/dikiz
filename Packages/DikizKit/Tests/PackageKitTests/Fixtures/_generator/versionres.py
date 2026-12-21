#!/usr/bin/env python3
"""Writes a Windows .res file holding one VS_VERSIONINFO resource (synthetic fixture data).
Usage: versionres.py <out.res> <exe|dll>"""
import struct, sys

def wstr(s):
    return (s + "\0").encode("utf-16-le")

def pad4(b):
    return b + b"\0" * ((4 - len(b) % 4) % 4)

def block(key, value=b"", wtype=1, value_len=None, children=b""):
    head_key = wstr(key)
    body = struct.pack("<HHH", 0, 0, wtype) + head_key
    body = pad4(body)
    body += value
    body = pad4(body) if children else body
    body += children
    vl = value_len if value_len is not None else len(value)
    return pad4(struct.pack("<HHH", len(body), vl, wtype) + body[6:])

def string_entry(k, v):
    val = wstr(v)
    return block(k, val, wtype=1, value_len=len(v) + 1)

def version_info(kind):
    fixed = struct.pack("<13I", 0xFEEF04BD, 0x00010000, (2 << 16) | 5, (0 << 16) | 7, (2 << 16) | 5, 0,
                        0x3F, 0, 0x00040004, 2 if kind == "dll" else 1, 0, 0, 0)
    strings = b"".join(string_entry(k, v) for k, v in [
        ("CompanyName", "Dikiz Fixtures"), ("FileDescription", "Synthetic test binary"),
        ("FileVersion", "2.5.0.7"), ("InternalName", "dikiz"), ("LegalCopyright", "Public domain test data"),
        ("OriginalFilename", "dikiz." + kind), ("ProductName", "Dikiz Fixture"), ("ProductVersion", "2.5")])
    table = block("040904b0", children=strings)
    sfi = block("StringFileInfo", children=table)
    var = block("Translation", struct.pack("<HH", 0x0409, 0x04B0), wtype=0)
    vfi = block("VarFileInfo", children=var)
    return block("VS_VERSION_INFO", fixed, wtype=0, children=sfi + vfi)

def res_entry(rtype, name, data, lang=0x0409, flags=0x0030):
    header = struct.pack("<II", len(data), 32) + struct.pack("<HH", 0xFFFF, rtype) + struct.pack("<HH", 0xFFFF, name)
    header += struct.pack("<IHHII", 0, flags, lang, 0, 0)
    return pad4(header + data)

out, kind = sys.argv[1], sys.argv[2]
with open(out, "wb") as f:
    f.write(res_entry(0, 0, b"", lang=0, flags=0))
    f.write(res_entry(16, 1, version_info(kind)))
