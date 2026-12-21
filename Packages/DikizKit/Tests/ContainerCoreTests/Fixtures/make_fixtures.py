#!/usr/bin/env python3 -I
"""Regenerates the synthetic ContainerCore fixtures.

Run from anywhere:  python3 -I Packages/DikizKit/Tests/ContainerCoreTests/Fixtures/make_fixtures.py
Needs: macOS zip/ditto/xar/aa/compress, Homebrew zstd, lz4, brotli, xz and libarchive's bsdtar (7z
writer). Everything is synthetic: tiny text, generated PNGs, fake secrets built from fragments.
RAR, deb, rpm, CRX and special zips are written by hand below (formats from their public specs).
"""
import base64, gzip, io, json, os, shutil, struct, subprocess, sys, tarfile, tempfile, time, zipfile, zlib, lzma, bz2

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = HERE
MTIME = 1_700_000_000          # 2023-11-14 22:13:20 UTC, fixed for golden output
BSDTAR = "/opt/homebrew/opt/libarchive/bin/bsdtar"
BREW = "/opt/homebrew/bin"


def run(*args, cwd=None, env=None):
    subprocess.run(list(args), check=True, cwd=cwd, env=env, stdout=subprocess.DEVNULL)


def out(name):
    return os.path.join(OUT, name)


def png(w, h, rgb, stripe=None):
    """Tiny RGB PNG with an optional horizontal stripe (page fixtures)."""
    rows = b""
    for y in range(h):
        c = stripe if stripe and (h // 3 <= y < h // 3 + 6) else rgb
        rows += b"\x00" + bytes(c) * w
    def chunk(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(rows, 9)) + chunk(b"IEND", b""))


def zinfo(name, mode=0o644, method=zipfile.ZIP_DEFLATED):
    zi = zipfile.ZipInfo(name, date_time=(2023, 11, 14, 22, 13, 20))
    zi.compress_type = method
    zi.external_attr = (mode | (0o040000 if name.endswith("/") else 0o100000)) << 16
    zi.create_system = 3
    return zi


def write_zip(path, files, comment=b""):
    with zipfile.ZipFile(path, "w") as z:
        for name, data in files:
            method = zipfile.ZIP_STORED if name.endswith("/") or name.endswith(".png") else zipfile.ZIP_DEFLATED
            z.writestr(zinfo(name, method=method), data)
        z.comment = comment


def tar_bytes(entries, fmt=tarfile.USTAR_FORMAT):
    """entries: (name, data|None for dir, kwargs)"""
    bio = io.BytesIO()
    with tarfile.open(fileobj=bio, mode="w", format=fmt) as t:
        for name, data, kw in entries:
            ti = tarfile.TarInfo(name)
            ti.mtime = MTIME
            ti.uname = ti.gname = "dikiz"
            ti.mode = kw.get("mode", 0o755 if data is None else 0o644)
            if kw.get("symlink"):
                ti.type = tarfile.SYMTYPE; ti.linkname = kw["symlink"]; t.addfile(ti)
            elif kw.get("hardlink"):
                ti.type = tarfile.LNKTYPE; ti.linkname = kw["hardlink"]; t.addfile(ti)
            elif data is None:
                ti.type = tarfile.DIRTYPE; t.addfile(ti)
            else:
                ti.size = len(data); t.addfile(ti, io.BytesIO(data))
    return bio.getvalue()


def gz(data, name=None):
    bio = io.BytesIO()
    with gzip.GzipFile(filename=name or "", mode="wb", fileobj=bio, mtime=MTIME) as g:
        g.write(data)
    return bio.getvalue()


def tool(data, *cmd):
    return subprocess.run(list(cmd), input=data, check=True, stdout=subprocess.PIPE).stdout


README = b"# Dikiz fixture\n\nSynthetic archive used by ContainerCoreTests.\n" + b"Lorem ipsum dolor sit amet. " * 20 + b"\n"
CODE = b"import Foundation\n\nprint(\"merhaba d\xc3\xbcnya\")\n"
# Built from fragments so this script itself contains no key header.
FAKE_KEY = ("-----BEGIN OPENSSH " + "PRIVATE KEY-----\nZmFrZS1rZXktZm9yLXRlc3RzLW9ubHk=\n-----END OPENSSH "
            + "PRIVATE KEY-----\n").encode()

TREE = [
    ("project/", None, {}),
    ("project/README.md", README, {}),
    ("project/src/", None, {}),
    ("project/src/main.swift", CODE, {}),
    ("project/src/T\u00fcrk\u00e7e \u00e7\u0131kt\u0131.txt", "\u015fe\u011fer \u0130stanbul\n".encode(), {}),
    ("project/assets/", None, {}),
    ("project/assets/logo.png", png(24, 24, (30, 110, 220)), {}),
    ("project/bin/run.sh", b"#!/bin/sh\necho hi\n", {"mode": 0o755}),
]


def make_zips():
    files = [(n, d if d is not None else b"") for n, d, _ in TREE]
    files += [("__MACOSX/", b""), ("__MACOSX/project/._README.md", b"\x00\x05\x16\x07appledouble"), ("project/.DS_Store", b"\x00\x00\x00\x01Bud1")]
    write_zip(out("project.zip"), files, comment=b"Dikiz test archive")
    # Nesting: outer.zip > level1.tar.gz > level2.zip > level3.zip (third level must not open).
    l3 = io.BytesIO(); write_zip(l3, [("deep.txt", b"too deep\n")])
    l2 = io.BytesIO(); write_zip(l2, [("level3.zip", l3.getvalue()), ("two.txt", b"level two\n")])
    l1 = gz(tar_bytes([("level2.zip", l2.getvalue(), {}), ("one.txt", b"level one\n", {})]), "level1.tar")
    write_zip(out("nested.zip"), [("level1.tar.gz", l1), ("outer.txt", b"outer\n")])
    # Hostile names.
    hostile = [("../evil.txt", b"x"), ("/abs/path.txt", b"x"), ("doc\u202etxt.exe", b"x"),
               ("ctrl\x01name.txt", b"x"), ("dup.txt", b"one"), ("dup.txt", b"two"), ("ok.txt", b"fine\n")]
    import warnings
    warnings.simplefilter("ignore")
    write_zip(out("hostile.zip"), hostile)
    # Header-only bomb: two entries claim 4 GB each (sizes patched in the central directory).
    b = io.BytesIO(); write_zip(b, [("zeros1.bin", b"\x00" * 1000), ("zeros2.bin", b"\x00" * 1000)])
    data = bytearray(b.getvalue())
    p = data.find(b"PK\x01\x02")
    while p >= 0:
        struct.pack_into("<I", data, p + 24, 0xFFFFFFF0)
        p = data.find(b"PK\x01\x02", p + 4)
    open(out("bomb-header.zip"), "wb").write(data)
    # Overlapping entries: a second central record points at the first local header.
    b = io.BytesIO(); write_zip(b, [("a.txt", b"A" * 100)])
    raw = b.getvalue()
    cd = raw.find(b"PK\x01\x02"); eocd = raw.find(b"PK\x05\x06")
    rec = raw[cd:eocd]
    rec2 = bytearray(rec); rec2 = rec2[:46] + b"b.txt" + rec2[46 + 5:]
    newcd = rec + bytes(rec2)
    e = bytearray(raw[eocd:])
    struct.pack_into("<HHI", e, 8, 2, 2, len(newcd))
    open(out("overlap.zip"), "wb").write(raw[:cd] + newcd + bytes(e))
    # Encrypted (traditional PKWARE) with a fake password.
    with tempfile.TemporaryDirectory() as d:
        open(os.path.join(d, "secret-plan.txt"), "wb").write(b"nothing to see\n")
        open(os.path.join(d, "public.txt"), "wb").write(b"public\n")
        os.utime(os.path.join(d, "secret-plan.txt"), (MTIME, MTIME)); os.utime(os.path.join(d, "public.txt"), (MTIME, MTIME))
        if os.path.exists(out("encrypted.zip")): os.remove(out("encrypted.zip"))
        utc = {"TZ": "UTC", "PATH": "/usr/bin:/bin"}     # zip stores local times
        run("/usr/bin/zip", "-q", "-X", "-P", "fakepass", out("encrypted.zip"), "secret-plan.txt", cwd=d, env=utc)
        run("/usr/bin/zip", "-q", "-X", out("encrypted.zip"), "public.txt", cwd=d, env=utc)
    # Methods: bzip2 (12) and lzma (14) entries.
    with zipfile.ZipFile(out("methods.zip"), "w") as z:
        z.writestr(zinfo("bzip2.txt", method=zipfile.ZIP_BZIP2), README)
        z.writestr(zinfo("lzma.txt", method=zipfile.ZIP_LZMA), README)
        z.writestr(zinfo("stored.txt", method=zipfile.ZIP_STORED), b"stored\n")
    # Zip64 records (hand-written: zip64 extra fields + zip64 EOCD + locator).
    write_zip64(out("zip64.zip"), [("big/one.txt", b"zip64 one\n"), ("big/two.txt", b"zip64 two\n" * 3)])
    # CP437 name without the UTF-8 flag, plus an Info-ZIP Unicode path extra field.
    write_cp437(out("cp437.zip"))
    # Self-extractor style prefix (offsets not adjusted).
    b = io.BytesIO(); write_zip(b, [("payload.txt", b"after a stub\n")])
    open(out("sfx.zip"), "wb").write(b"MZ" + b"\x90" * 1022 + b.getvalue())
    # A secret file and an image inside an archive.
    write_zip(out("mixed.zip"), [("keys/id_ed25519", FAKE_KEY), ("notes/config.txt", b"token = " + FAKE_KEY),
                                 ("img/photo.png", png(40, 30, (200, 60, 40))), ("data/blob.bin", bytes(range(256)) * 2)])


def write_zip64(path, files):
    body = b""; central = b""
    for name, data in files:
        crc = zlib.crc32(data) & 0xFFFFFFFF
        n = name.encode()
        extra_local = struct.pack("<HHQQ", 1, 16, len(data), len(data))
        local = struct.pack("<IHHHHHIIIHH", 0x04034b50, 45, 0, 0, 0, 0x5B6E, crc, 0xFFFFFFFF, 0xFFFFFFFF, len(n), len(extra_local)) + n + extra_local
        off = len(body)
        body += local + data
        extra = struct.pack("<HHQQQ", 1, 24, len(data), len(data), off)
        central += struct.pack("<IHHHHHHIIIHHHHHII", 0x02014b50, 0x031E, 45, 0, 0, 0, 0x5B6E, crc, 0xFFFFFFFF, 0xFFFFFFFF,
                               len(n), len(extra), 0, 0, 0, 0o100644 << 16, 0xFFFFFFFF) + n + extra
    cd_off = len(body)
    eocd64_off = cd_off + len(central)
    eocd64 = struct.pack("<IQHHIIQQQQ", 0x06064b50, 44, 45, 45, 0, 0, len(files), len(files), len(central), cd_off)
    loc = struct.pack("<IIQI", 0x07064b50, 0, eocd64_off, 1)
    eocd = struct.pack("<IHHHHIIH", 0x06054b50, 0, 0, 0xFFFF, 0xFFFF, 0xFFFFFFFF, 0xFFFFFFFF, 0)
    open(path, "wb").write(body + central + eocd64 + loc + eocd)


def write_cp437(path):
    entries = [(b"\x81ber.txt", b"uber\n", b""), (b"plain.txt", b"x\n", b"")]
    uname = "\u00fcnicode-\u015f.txt".encode()
    raw = b"unicode.txt"
    extra = struct.pack("<HHBI", 0x7075, 5 + len(uname), 1, zlib.crc32(raw) & 0xFFFFFFFF) + uname
    entries.append((raw, b"unicode\n", extra))
    body = b""; central = b""
    for n, data, ex in entries:
        crc = zlib.crc32(data) & 0xFFFFFFFF
        off = len(body)
        body += struct.pack("<IHHHHHIIIHH", 0x04034b50, 10, 0, 0, 0, 0x5B6E, crc, len(data), len(data), len(n), len(ex)) + n + ex + data
        central += struct.pack("<IHHHHHHIIIHHHHHII", 0x02014b50, 0x0014, 10, 0, 0, 0, 0x5B6E, crc, len(data), len(data),
                               len(n), len(ex), 0, 0, 0, 0, off) + n + ex
    eocd = struct.pack("<IHHHHIIH", 0x06054b50, 0, 0, len(entries), len(entries), len(central), len(body), 0)
    open(path, "wb").write(body + central + eocd)


def make_tars():
    open(out("project.tar"), "wb").write(tar_bytes(TREE + [("project/link-to-readme", None, {"symlink": "README.md"}),
                                                           ("project/hard-readme", None, {"hardlink": "project/README.md"}),
                                                           ("project/" + "very-long-directory-name/" * 5 + "file.txt", b"long path\n", {})]))
    t = tar_bytes(TREE)
    open(out("project.tgz"), "wb").write(gz(t, "project.tar"))
    open(out("project.tar.bz2"), "wb").write(bz2.compress(t, 9))
    open(out("project.txz"), "wb").write(lzma.compress(t, format=lzma.FORMAT_XZ))
    open(out("project.tar.zst"), "wb").write(tool(t, BREW + "/zstd", "-q", "-19", "-c"))
    open(out("project.tar.lz4"), "wb").write(tool(t, BREW + "/lz4", "-q", "-9", "-c"))
    open(out("project.tar.lzma"), "wb").write(lzma.compress(t, format=lzma.FORMAT_ALONE))
    open(out("project.tar.Z"), "wb").write(tool(t, "/usr/bin/compress", "-c"))
    open(out("gnu-longname.tar"), "wb").write(tar_bytes([("g/" + "x" * 150 + ".txt", b"gnu\n", {})], fmt=tarfile.GNU_FORMAT))
    open(out("pax.tar"), "wb").write(tar_bytes([("p/" + "\u00e7" * 120 + ".txt", b"pax\n", {})], fmt=tarfile.PAX_FORMAT))
    open(out("hostile.tar"), "wb").write(tar_bytes([("../escape.txt", b"x", {}), ("/etc/abs.txt", b"x", {}),
                                                    ("suid-bin", b"\x7fELF", {"mode": 0o4755}),
                                                    ("passwd-link", None, {"symlink": "/etc/passwd"})]))
    full = gz(t, "project.tar")
    open(out("truncated.tgz"), "wb").write(full[: len(full) * 2 // 3])


def tar_member(name, size=b"", typ=b"0", data=b"", extra=b""):
    """One raw tar member; `size` is the 12-byte field, `extra` (from byte 345) the old GNU sparse fields."""
    h = bytearray(512)
    for at, field in ((0, name.encode()), (100, b"0000644"), (108, b"0000000"), (116, b"0000000"), (124, size or b"%011o" % len(data)),
                      (136, b"%011o" % MTIME), (148, b" " * 8), (156, typ), (257, b"ustar  \x00"), (345, extra)):
        h[at:at + len(field)] = field
    h[148:156] = b"%06o\x00 " % sum(h)
    return bytes(h) + data + b"\x00" * (-len(data) % 512)


def pax_member(records):
    body = b""
    for k, v in records:
        rest = (" %s=%s\n" % (k, v)).encode()
        n = len(rest) + 1
        while len(str(n)) + len(rest) != n: n += 1
        body += str(n).encode() + rest
    return tar_member("PaxHeaders/x", typ=b"x", data=body)


def make_sparse():
    """Files with holes: old GNU "S" with an extension block (six ranges), and pax sparse 1.0."""
    parts = [(i * 4096, b"part %d\n" % i) for i in range(6)]
    real = 6 * 4096
    pair = lambda at, n: b"%011o\x00%011o\x00" % (at, n)
    maps = [pair(at, len(d)) for at, d in parts]
    stored = b"".join(d for _, d in parts)
    extra = b"\x00" * 41 + b"".join(maps[:4]) + b"\x01" + b"%011o" % real
    old = tar_member("sparse/old-gnu.bin", size=b"%011o" % len(stored), typ=b"S", extra=extra)
    old += b"".join(maps[4:]).ljust(512, b"\x00") + stored.ljust(512, b"\x00")
    table = ("%d\n" % len(parts) + "".join("%d\n%d\n" % (at, len(d)) for at, d in parts)).encode().ljust(512, b"\x00")
    new = pax_member([("GNU.sparse.major", 1), ("GNU.sparse.minor", 0), ("GNU.sparse.name", "sparse/pax.bin"), ("GNU.sparse.realsize", real)])
    new += tar_member("sparse/GNUSparseFile.0/pax.bin", data=table + stored)
    open(out("sparse.tar"), "wb").write(old + new + tar_member("sparse/after.txt", data=b"after\n") + b"\x00" * 1024)


def make_crafted():
    """Headers with numbers no 64-bit signed integer holds: each one crashed the first version."""
    os.makedirs(out("crafted"), exist_ok=True)
    end = b"\x00" * 1024
    open(out("crafted/size-base256.tar"), "wb").write(tar_member("huge", size=b"\x80\x00\x00\x00" + b"\xff" * 8) + end)
    open(out("crafted/size-pax.tar"), "wb").write(pax_member([("size", 2 ** 64 - 1)]) + tar_member("huge") + end)
    lead = struct.pack(">4sBBhh66shh16s", b"\xed\xab\xee\xdb", 3, 0, 0, 1, b"x".ljust(66, b"\x00"), 1, 5, b"\x00" * 16)
    hdr = rpm_header([(1000, 6, "x"), (1116, 5, [2 ** 63]), (1117, 8, ["file"]), (1118, 8, ["/dir/"])])
    open(out("crafted/dirindex.rpm"), "wb").write(lead + rpm_header([]) + hdr)
    ctl = tar_bytes([("./control", b"Package: x\nVersion: 1\nInstalled-Size: 18446744073709551615\n", {})])
    open(out("crafted/installed-size.deb"), "wb").write(ar_archive([("debian-binary", b"2.0\n"), ("control.tar.gz", gz(ctl)), ("data.tar.gz", gz(end))]))


def make_singles():
    md = README * 3
    open(out("readme.md.gz"), "wb").write(gz(md, "readme.md"))
    open(out("notes.txt.bz2"), "wb").write(bz2.compress(md))
    open(out("data.json.xz"), "wb").write(lzma.compress(json.dumps({"name": "dikiz", "items": list(range(20))}, indent=2).encode()))
    open(out("log.txt.zst"), "wb").write(tool(md, BREW + "/zstd", "-q", "-c"))
    open(out("text.lz4"), "wb").write(tool(md, BREW + "/lz4", "-q", "-c"))
    open(out("text.lzma"), "wb").write(lzma.compress(md, format=lzma.FORMAT_ALONE))
    open(out("text.Z"), "wb").write(tool(md, "/usr/bin/compress", "-c"))
    open(out("page.html.br"), "wb").write(tool(b"<!doctype html><title>x</title><p>brotli</p>\n" * 4, BREW + "/brotli", "-c"))
    open(out("photo.png.gz"), "wb").write(gz(png(32, 20, (20, 160, 90)), "photo.png"))
    open(out("id_ed25519.gz"), "wb").write(gz(FAKE_KEY, "id_ed25519"))
    open(out("blob.bin.gz"), "wb").write(gz(bytes(range(256)) * 4, "blob.bin"))
    open(out("multi.gz"), "wb").write(gz(b"first member\n", "multi") + gz(b"second member\n", "multi"))
    open(out("not-really.gz"), "wb").write(b"\x1f\x8b\x08\x00garbage that is not deflate" * 3)


def make_7z():
    with tempfile.TemporaryDirectory() as d:
        for name, data, _ in TREE:
            p = os.path.join(d, name)
            if data is None: os.makedirs(p, exist_ok=True); continue
            os.makedirs(os.path.dirname(p), exist_ok=True); open(p, "wb").write(data)
        for root, dirs, files in os.walk(d):
            for x in dirs + files: os.utime(os.path.join(root, x), (MTIME, MTIME))
        if os.path.exists(out("project.7z")): os.remove(out("project.7z"))
        run(BSDTAR, "--format", "7zip", "-cf", out("project.7z"), "project", cwd=d)


def make_encrypted_7z():
    """7z whose header is packed with the AES coder (06F10701): only the fact can be shown."""
    packed = bytes(range(32))
    nxt = (b"\x17" b"\x06\x00\x01\x09\x20\x00"                    # EncodedHeader; PackInfo: pos 0, 1 stream, 32 bytes
           b"\x07\x0b\x01\x00\x01\x24\x06\xf1\x07\x01\x02\x13\x00"  # UnpackInfo: 1 folder, AES coder, 2 property bytes
           b"\x0c\x20\x00" b"\x00")                               # unpack size 32
    start = struct.pack("<QQI", len(packed), len(nxt), zlib.crc32(nxt) & 0xFFFFFFFF)
    open(out("encrypted-headers.7z"), "wb").write(
        b"7z\xbc\xaf\x27\x1c\x00\x04" + struct.pack("<I", zlib.crc32(start) & 0xFFFFFFFF) + start + packed + nxt)


# --- RAR writers (stored files only), from the RAR 5.0 / RAR 2.9 technical notes ---

def vint(n):
    b = bytearray()
    while True:
        x = n & 0x7F; n >>= 7
        b.append(x | (0x80 if n else 0))
        if not n: return bytes(b)


def rar5_block(htype, hflags, body, extra=b"", data=b""):
    fields = vint(htype) + vint(hflags)
    if hflags & 1: fields += vint(len(extra))
    if hflags & 2: fields += vint(len(data))
    fields += body + extra
    hsize = vint(len(fields))
    crc = zlib.crc32(hsize + fields) & 0xFFFFFFFF
    return struct.pack("<I", crc) + hsize + fields + data


def rar5(path, files, volume=None):
    out_b = b"Rar!\x1a\x07\x01\x00"
    arch_flags = 0
    body = b""
    if volume is not None:
        arch_flags |= 1
        if volume > 1: arch_flags |= 2
    body = vint(arch_flags) + (vint(volume - 1) if volume and volume > 1 else b"")
    out_b += rar5_block(1, 0, body)
    for name, data in files:
        is_dir = data is None
        d = b"" if is_dir else data
        fflags = (1 if is_dir else 0) | 2 | (0 if is_dir else 4)
        fbody = vint(fflags) + vint(len(d)) + vint(0o40755 if is_dir else 0o100644)
        fbody += struct.pack("<I", MTIME)
        if not is_dir: fbody += struct.pack("<I", zlib.crc32(d) & 0xFFFFFFFF)
        fbody += vint(0) + vint(1) + vint(len(name.encode())) + name.encode()      # store, Unix host
        out_b += rar5_block(2, 2, fbody, data=d)
    out_b += rar5_block(5, 0, vint(1 if volume else 0))
    open(path, "wb").write(out_b)


def rar4(path, files):
    def block(htype, flags, body, add=b""):
        head = struct.pack("<BHH", htype, flags, 7 + len(body)) + body
        crc = zlib.crc32(head) & 0xFFFF
        return struct.pack("<H", crc) + head + add
    data_out = b"Rar!\x1a\x07\x00"
    data_out += block(0x73, 0, struct.pack("<HI", 0, 0))
    dos_time = (22 << 11) | (13 << 5) | 10
    dos_date = ((2023 - 1980) << 9) | (11 << 5) | 14
    for name, data in files:
        n = name.encode()
        body = struct.pack("<IIBIIBBHI", len(data), len(data), 3, zlib.crc32(data) & 0xFFFFFFFF,
                           (dos_date << 16) | dos_time, 29, 0x30, len(n), 0o100644) + n
        data_out += block(0x74, 0x8000, body, data)
    data_out += block(0x7B, 0x4000, b"")
    open(path, "wb").write(data_out)


def make_rars():
    files = [("project/README.md", README), ("project/src/main.swift", CODE), ("project/notes/", None)]
    rar5(out("project.rar"), files)
    rar4(out("project-rar4.rar"), [("project/README.md", README), ("project/main.swift", CODE)])
    rar5(out("volume.part2.rar"), [("part/two.txt", b"second volume\n")], volume=2)
    # Encrypted headers: RAR 5 encryption header (AES-256, KDF count 15, salt), then opaque bytes.
    crypt = vint(0) + vint(0) + bytes([15]) + bytes(range(16))
    open(out("encrypted-headers.rar"), "wb").write(b"Rar!\x1a\x07\x01\x00" + rar5_block(4, 0, crypt) + bytes(range(64)))


# --- Developer packages ---

def make_dev():
    write_zip(out("dikiz_demo-1.2.0-py3-none-any.whl"), [
        ("dikiz_demo/__init__.py", b"__version__ = '1.2.0'\n"),
        ("dikiz_demo-1.2.0.dist-info/METADATA", b"Metadata-Version: 2.1\nName: dikiz-demo\nVersion: 1.2.0\nSummary: Demo wheel for Dikiz\n"
         b"Author: Dikiz Tests\nLicense: MIT\nRequires-Python: >=3.9\nRequires-Dist: requests (>=2)\n\nLong description.\n"),
        ("dikiz_demo-1.2.0.dist-info/WHEEL", b"Wheel-Version: 1.0\nGenerator: test\nRoot-Is-Purelib: true\nTag: py3-none-any\n"),
        ("dikiz_demo-1.2.0.dist-info/RECORD", b"")])
    write_zip(out("Dikiz.Demo.2.0.1.nupkg"), [
        ("Dikiz.Demo.nuspec", b"<?xml version=\"1.0\"?><package xmlns=\"http://schemas.microsoft.com/packaging/2013/05/nuspec.xsd\"><metadata>"
         b"<id>Dikiz.Demo</id><version>2.0.1</version><authors>Dikiz Tests</authors><description>Demo NuGet package</description>"
         b"<license type=\"expression\">MIT</license></metadata></package>"),
        ("lib/net8.0/Dikiz.Demo.dll", b"MZ\x90\x00fake")])
    write_zip(out("dikiz-demo-0.3.0.vsix"), [
        ("extension.vsixmanifest", b"<?xml version=\"1.0\"?><PackageManifest Version=\"2.0.0\" xmlns=\"http://schemas.microsoft.com/developer/vsx-schema/2011\">"
         b"<Metadata><Identity Language=\"en-US\" Id=\"dikiz-demo\" Version=\"0.3.0\" Publisher=\"dikiz\"/><DisplayName>Dikiz Demo</DisplayName>"
         b"<Description>Demo extension</Description></Metadata></PackageManifest>"),
        ("extension/package.json", json.dumps({"name": "dikiz-demo", "version": "0.3.0", "publisher": "dikiz", "engines": {"vscode": "^1.90.0"}}).encode())])
    manifest = json.dumps({"manifest_version": 3, "name": "Dikiz Demo", "version": "1.0.4", "description": "Demo add-on",
                           "permissions": ["storage", "tabs"], "browser_specific_settings": {"gecko": {"id": "demo@dikiz.test"}}}).encode()
    write_zip(out("dikiz-demo.xpi"), [("manifest.json", manifest), ("background.js", b"console.log('x')\n")])
    inner = io.BytesIO(); write_zip(inner, [("manifest.json", manifest), ("icon.png", png(16, 16, (10, 120, 60)))])
    header = b"\x0a\x00"            # tiny protobuf-ish header (content is opaque to us)
    open(out("dikiz-demo.crx"), "wb").write(b"Cr24" + struct.pack("<II", 3, len(header)) + header + inner.getvalue())
    write_zip(out("dikiz-web.war"), [
        ("META-INF/MANIFEST.MF", b"Manifest-Version: 1.0\r\nImplementation-Title: Dikiz Web\r\nImplementation-Version: 4.5\r\nCreated-By: test\r\n\r\n"),
        ("WEB-INF/web.xml", b"<?xml version=\"1.0\"?><web-app><display-name>Dikiz Web App</display-name></web-app>"),
        ("WEB-INF/classes/App.class", b"\xca\xfe\xba\xbe\x00\x00\x00\x41"), ("index.html", b"<p>hi</p>\n")])
    meta = (b"--- !ruby/object:Gem::Specification\nname: dikiz-demo\nversion: !ruby/object:Gem::Version\n  version: 0.9.1\n"
            b"summary: Demo gem\nauthors:\n- Dikiz Tests\nlicenses:\n- MIT\nhomepage: https://example.invalid/dikiz\n")
    gem = tar_bytes([("metadata.gz", gz(meta, "metadata"), {}), ("data.tar.gz", gz(tar_bytes([("lib/demo.rb", b"puts 1\n", {})])), {}),
                     ("checksums.yaml.gz", gz(b"---\n"), {})])
    open(out("dikiz-demo-0.9.1.gem"), "wb").write(gem)
    crate = gz(tar_bytes([("dikiz-demo-0.4.2/Cargo.toml", b"[package]\nname = \"dikiz-demo\"\nversion = \"0.4.2\"\nedition = \"2021\"\n"
                                                        b"description = \"Demo crate\"\nlicense = \"MIT OR Apache-2.0\"\n\n[dependencies]\nserde = \"1\"\n", {}),
                          ("dikiz-demo-0.4.2/src/lib.rs", b"pub fn x() {}\n", {})]))
    open(out("dikiz-demo-0.4.2.crate"), "wb").write(crate)
    write_zip(out("android-lib.aar"), [
        ("AndroidManifest.xml", b"<?xml version=\"1.0\"?><manifest xmlns:android=\"http://schemas.android.com/apk/res/android\" package=\"test.dikiz.lib\" android:versionName=\"1.1\"/>"),
        ("classes.jar", b"PK\x05\x06" + b"\x00" * 18), ("R.txt", b"")])


# --- Apple archives ---

def make_apple():
    with tempfile.TemporaryDirectory() as d:
        src = os.path.join(d, "Demo")
        os.makedirs(os.path.join(src, "Sub"))
        open(os.path.join(src, "hello.txt"), "wb").write(b"hello apple archive\n")
        open(os.path.join(src, "Sub", "data.json"), "wb").write(b"{\"a\": 1}\n")
        for root, dirs, files in os.walk(src):
            for x in dirs + files: os.utime(os.path.join(root, x), (MTIME, MTIME))
        os.utime(src, (MTIME, MTIME))
        for name in ("demo.aar", "demo.yaa"):
            if os.path.exists(out(name)): os.remove(out(name))
        run("/usr/bin/aa", "archive", "-d", src, "-o", out("demo.aar"), "-exclude-field", "uid,gid")
        run("/usr/bin/aa", "archive", "-d", src, "-o", out("demo.yaa"), "-a", "raw", "-exclude-field", "uid,gid")
    tree = [("Demo", "directory", None), ("Demo/Sub", "directory", None), ("Demo/Sub/data.json", "file", b"{\"a\": 1}\n"),
            ("Demo/hello.txt", "file", b"hello apple archive\n")]
    open(out("demo.cpgz"), "wb").write(gz(cpio_odc([(n, 0o40755 if t == "directory" else 0o100644, d or b"") for n, t, d in tree])))
    write_xar(out("demo.xar"), tree)
    write_xar(out("turkish.xar"), [("Belgeler", "directory", None), ("Belgeler/G\u00f6r\u00fc\u015fme notlar\u0131.txt", "file", "\u0130lk g\u00f6r\u00fc\u015fme\n".encode())])
    meta = (b"<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<plist version=\"1.0\"><dict>"
            b"<key>Version</key><integer>1</integer><key>UncompressedSize</key><integer>32</integer></dict></plist>\n")
    write_xar(out("demo.xip"), [("Content", "file", b"pbzx" + b"\x00" * 32), ("Metadata", "file", meta)], signed=True)
    plist = (b"<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<plist version=\"1.0\"><dict><key>ProductVersion</key><string>27.3</string>"
             b"<key>ProductBuildVersion</key><string>27D42</string><key>SupportedProductTypes</key><array><string>Mac99,1</string></array></dict></plist>\n")
    write_zip(out("Demo_27.3_27D42_Restore.ipsw"), [("Restore.plist", plist), ("BuildManifest.plist", plist), ("Firmware/", b"")])


def cpio_odc(entries):
    b = b""
    for i, (name, mode, data) in enumerate(entries + [("TRAILER!!!", 0, b"")]):
        n = name.encode() + b"\x00"
        b += b"070707" + b"%06o%06o%06o%06o%06o%06o%06o%011o%06o%011o" % (0, i + 1, mode, 0, 0, 1, 0, MTIME, len(n), len(data)) + n + data
    return b


def write_xar(path, tree, signed=False):
    """Own xar writer: zlib TOC + heap (sha1 TOC checksum first), zlib-encoded file data."""
    import hashlib
    heap = b"\x00" * 20
    files_xml = {}
    ids = 0
    order = []
    for name, typ, data in tree:
        ids += 1
        last = name.split("/")[-1]
        tag = "<name>%s</name>" % last if last.isascii() else '<name enctype="base64">%s</name>' % base64.b64encode(last.encode()).decode()   # as xar does
        x = '<file id="%d">%s<type>%s</type><mode>%s</mode><mtime>2023-11-14T22:13:20Z</mtime>' % (
            ids, tag, typ, "0755" if typ == "directory" else "0644")
        if data is not None:
            z = zlib.compress(data, 9)
            x += ('<data><length>%d</length><offset>%d</offset><size>%d</size><encoding style="application/x-gzip"/>'
                  '<archived-checksum style="sha1">%s</archived-checksum><extracted-checksum style="sha1">%s</extracted-checksum></data>') % (
                len(z), len(heap), len(data), hashlib.sha1(z).hexdigest(), hashlib.sha1(data).hexdigest())
            heap += z
        files_xml[name] = [x, []]
        parent = name.rsplit("/", 1)[0] if "/" in name else None
        if parent: files_xml[parent][1].append(name)
        else: order.append(name)
    def render(n):
        x, kids = files_xml[n]
        return x + "".join(render(k) for k in kids) + "</file>"
    sig = ""
    if signed:
        sig = ('<signature style="RSA"><offset>20</offset><size>256</size><KeyInfo xmlns="http://www.w3.org/2000/09/xmldsig#">'
               '<X509Data><X509Certificate>bm90LWEtcmVhbC1jZXJ0aWZpY2F0ZQ==</X509Certificate></X509Data></KeyInfo></signature>')
    toc = ('<?xml version="1.0" encoding="UTF-8"?>\n<xar><toc><checksum style="sha1"><offset>0</offset><size>20</size></checksum>'
           '<creation-time>2023-11-14T22:13:20</creation-time>%s%s</toc></xar>\n') % (sig, "".join(render(n) for n in order))
    zt = zlib.compress(toc.encode(), 9)
    heap = hashlib.sha1(zt).digest() + heap[20:]
    header = struct.pack(">4sHHQQI", b"xar!", 28, 1, len(zt), len(toc.encode()), 1)
    open(path, "wb").write(header + zt + heap)


# --- deb / rpm ---

def ar_archive(members):
    b = b"!<arch>\n"
    for name, data in members:
        b += (name.ljust(16) + str(MTIME).ljust(12) + "0".ljust(6) + "0".ljust(6) + "100644".ljust(8) + str(len(data)).ljust(10) + "`\n").encode()
        b += data + (b"\n" if len(data) % 2 else b"")
    return b


def make_deb():
    control = (b"Package: dikiz-demo\nVersion: 1.0-1\nArchitecture: arm64\nMaintainer: Dikiz Tests <tests@example.invalid>\n"
               b"Installed-Size: 12\nSection: utils\nDepends: libc6 (>= 2.31)\nDescription: Demo package\n Longer description line.\n .\n Second paragraph.\n")
    ctl = tar_bytes([("./", None, {}), ("./control", control, {}), ("./postinst", b"#!/bin/sh\nexit 0\n", {"mode": 0o755})])
    data = tar_bytes([("./", None, {}), ("./usr/", None, {}), ("./usr/bin/", None, {}), ("./usr/bin/dikiz-demo", b"#!/bin/sh\necho demo\n", {"mode": 0o755}),
                      ("./usr/share/doc/dikiz-demo/copyright", b"MIT\n", {})])
    open(out("dikiz-demo_1.0-1_arm64.deb"), "wb").write(ar_archive([("debian-binary", b"2.0\n"), ("control.tar.gz", gz(ctl)),
                                                                     ("data.tar.xz", lzma.compress(data, format=lzma.FORMAT_XZ))]))
    zst = BREW + "/zstd"
    open(out("dikiz-demo-zst.deb"), "wb").write(ar_archive([("debian-binary", b"2.0\n"), ("control.tar.zst", tool(ctl, zst, "-q", "-c")),
                                                            ("data.tar.zst", tool(data, zst, "-q", "-c"))]))


def rpm_header(tags):
    """tags: list of (tag, type, value). Returns header bytes."""
    index = b""; store = b""
    for tag, typ, val in sorted(tags):
        if typ == 6:  # string
            if len(store) % 1: pass
            off = len(store); store += val.encode() + b"\x00"; count = 1
        elif typ == 8:  # string array
            off = len(store); store += b"".join(v.encode() + b"\x00" for v in val); count = len(val)
        elif typ == 4:  # int32
            while len(store) % 4: store += b"\x00"
            off = len(store); store += b"".join(struct.pack(">I", v) for v in val); count = len(val)
        elif typ == 5:  # int64
            while len(store) % 8: store += b"\x00"
            off = len(store); store += b"".join(struct.pack(">Q", v) for v in val); count = len(val)
        elif typ == 3:  # int16
            while len(store) % 2: store += b"\x00"
            off = len(store); store += b"".join(struct.pack(">H", v) for v in val); count = len(val)
        elif typ == 7:
            off = len(store); store += val; count = len(val)
        index += struct.pack(">IIII", tag, typ, off, count)
    return struct.pack(">4s4sII", b"\x8e\xad\xe8\x01", b"\x00" * 4, len(tags), len(store)) + index + store


def cpio_newc(entries):
    b = b""
    ino = 1
    for name, mode, data in entries + [("TRAILER!!!", 0, b"")]:
        n = name.encode() + b"\x00"
        h = b"070701" + b"".join(b"%08X" % v for v in (ino, mode, 0, 0, 1, MTIME, len(data), 0, 0, 0, 0, len(n), 0))
        b += h + n
        b += b"\x00" * ((4 - len(b) % 4) % 4)
        b += data
        b += b"\x00" * ((4 - len(b) % 4) % 4)
        ino += 1
    return b


def make_rpm():
    files = [("/usr/bin/dikiz-demo", 0o100755, b"#!/bin/sh\necho rpm demo\n"), ("/usr/share/doc/dikiz-demo/README", 0o100644, README)]
    payload = gz(cpio_newc([("." + p, m, d) for p, m, d in files]))
    lead = struct.pack(">4sBBhh66shh16s", b"\xed\xab\xee\xdb", 3, 0, 0, 1, b"dikiz-demo-1.0-1".ljust(66, b"\x00"), 1, 5, b"\x00" * 16)
    sig = rpm_header([(1000, 4, [len(payload)])])
    sig += b"\x00" * ((8 - len(sig) % 8) % 8)
    hdr = rpm_header([
        (1000, 6, "dikiz-demo"), (1001, 6, "1.0"), (1002, 6, "1"), (1004, 8, ["Demo RPM for Dikiz"]), (1006, 4, [MTIME]),
        (1009, 4, [sum(len(d) for _, _, d in files)]), (1014, 6, "MIT"), (1020, 6, "https://example.invalid/dikiz"), (1022, 6, "aarch64"),
        (1024, 6, "/sbin/ldconfig"), (1028, 4, [len(d) for _, _, d in files]), (1030, 3, [m for _, m, _ in files]),
        (1034, 4, [MTIME, MTIME]), (1049, 8, ["/bin/sh", "rpmlib(CompressedFileNames)"]),
        (1116, 4, [0, 1]), (1117, 8, ["dikiz-demo", "README"]), (1118, 8, ["/usr/bin/", "/usr/share/doc/dikiz-demo/"]),
        (1124, 6, "cpio"), (1125, 6, "gzip")])
    open(out("dikiz-demo-1.0-1.aarch64.rpm"), "wb").write(lead + sig + hdr + payload)


# --- Comics ---

PAGES = [png(60, 90, (230, 70, 60), (255, 255, 255)), png(60, 90, (60, 150, 230), (255, 255, 255)), png(60, 90, (90, 190, 90), (255, 255, 255))]
COMICINFO = (b"<?xml version=\"1.0\"?><ComicInfo><Title>Synthetic Adventure</Title><Series>Dikiz Comics</Series><Number>7</Number>"
             b"<Writer>Test Writer</Writer><PageCount>3</PageCount></ComicInfo>")


def make_comics():
    names = ["page10.png", "page2.png", "page1.png"]           # natural order: 1, 2, 10
    pages = list(zip(names, [PAGES[2], PAGES[1], PAGES[0]]))
    write_zip(out("demo.cbz"), [("ComicInfo.xml", COMICINFO)] + pages + [("__MACOSX/._page1.png", b"\x00\x05\x16\x07")])
    rar5(out("demo.cbr"), pages)
    open(out("demo.cbt"), "wb").write(tar_bytes([(n, d, {}) for n, d in pages]))
    with tempfile.TemporaryDirectory() as d:
        for n, data in pages:
            open(os.path.join(d, n), "wb").write(data); os.utime(os.path.join(d, n), (MTIME, MTIME))
        if os.path.exists(out("demo.cb7")): os.remove(out("demo.cb7"))
        run(BSDTAR, "--format", "7zip", "-cf", out("demo.cb7"), *names, cwd=d)


if __name__ == "__main__":
    make_zips(); make_tars(); make_sparse(); make_crafted(); make_singles(); make_7z(); make_encrypted_7z(); make_rars(); make_dev(); make_apple(); make_deb(); make_rpm(); make_comics()
    print("ok")
