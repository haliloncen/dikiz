#!/usr/bin/env python3
"""Writes the synthetic text fixtures of PlainKitTests (run from this folder).

Everything here is invented sample text; no owner files, no real secrets.
Binary fixtures (Mach-O, ELF, PE, magic bytes) are built in Swift by the tests themselves.
"""
import os

here = os.path.dirname(os.path.abspath(__file__))

def write(name, data):
    with open(os.path.join(here, name), "wb") as f:
        f.write(data)

turkish = ("Pijamalı hasta yağız şoföre çabucak güvendi.\n"
           "İĞÜŞÖÇ ığüşöç — Windows-1254 örneği\n"
           "Satır üç: Ağaç, dağ, ılık, şeker.\n")
write("tr-cp1254.txt", turkish.replace("—", "-").encode("cp1254"))
write("tr-iso8859-9.txt", turkish.replace("—", "-").encode("iso8859_9"))
write("utf16le-nobom.txt", "UTF-16 without BOM: Türkçe metin\nsecond line\n".encode("utf-16-le"))
write("crlf-notes.txt", "first line\r\nsecond line\r\nthird line\r\n".encode("ascii"))
art = ("\u2554" + "\u2550" * 30 + "\u2557\n"
       "\u2551" + "  DIKIZ TEST RELEASE  (c) 2026".ljust(30) + "\u2551\n"
       "\u255a" + "\u2550" * 30 + "\u255d\n"
       "  \u2591\u2592\u2593\u2588 synthetic nfo \u2588\u2593\u2592\u2591\n")
write("cp437.nfo", art.encode("cp437"))
write("Dockerfile", b"FROM swift:6.0 AS build\n# build stage\nWORKDIR /src\nCOPY . .\nRUN swift build -c release\n\nFROM ubuntu:24.04\nCOPY --from=build /src/.build/release/app /usr/local/bin/app\nENTRYPOINT [\"app\"]\n")
write("Justfile", b"# tasks\ndefault: build\n\nbuild:\n\tswift build\n\ntest: build\n\tswift test\n")
write("gitignore.fixture", b"# dependencies\nnode_modules/\n.build/\n*.log\n!keep.log\n/dist\n")
write("codeowners.fixture", b"# owners\n*.swift @dikiz/maintainers\n/docs/ @writer\n")
write("env.fixture", b"# sample settings\nDATABASE_URL=postgres://localhost:5432/app\nexport API_TOKEN=\"tok-123456\"\nMULTI='line one\nline two'\nEMPTY=\nPORT = 8080\n")
write("deploy", b"#!/usr/bin/env bash\nset -euo pipefail\necho \"deploying $1\"\nexit 0\n")
write("notes", "Plain notes without an extension.\nİkinci satır UTF-8.\n".encode("utf-8"))
write("LICENSE", b"MIT License\n\nCopyright (c) 2026 Example\n\nPermission is hereby granted, free of charge, to any person obtaining a copy.\n")
