#!/usr/bin/env python3
"""Synthetic fixture writer for PackageKitTests.

Everything here is made-up test data: no real apps, no real keys. Run through
make-fixtures.zsh, which also drives the real tools (pkgbuild, clang, aapt2, ...).

  synth.py png <out> <size> <r,g,b> [cgbi]
  synth.py udif <out.dmg> [--signature-file <blob>]
  synth.py encrypted <out.dmg>
  synth.py sparse <out.sparseimage>
  synth.py iso <out.iso>
  synth.py gpt <out.img>
  synth.py mbr <out.img>
  synth.py wasm <out.wasm>
  synth.py ova <out.ova> <ovf file>
  synth.py qcow2 <out>
  synth.py xar-sign <in.pkg> <out.pkg> <cert.der>
  synth.py scrub-xar <in.pkg> <out.pkg>
  synth.py bzip2-xar <in.pkg> <out.pkg>
  synth.py floppy <out.img>
  synth.py component <out.wasm>
  synth.py localised-pass <out.pkpass>
"""
import plistlib
import struct
import sys
import tarfile
import io
import zlib


# ---------------------------------------------------------------- PNG

def png_chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)


def make_png(size, rgb, cgbi=False):
    """A rounded square with a lighter disc, RGBA. cgbi=True writes Apple's 'crushed' variant
    (CgBI chunk, BGRA premultiplied, raw deflate without zlib header), like Xcode's iOS icons."""
    w = h = size
    r0, g0, b0 = rgb
    rows = bytearray()
    radius = size * 0.22
    for y in range(h):
        rows.append(0)
        for x in range(w):
            # rounded-rect mask
            dx = max(radius - x, 0, x - (w - 1 - radius))
            dy = max(radius - y, 0, y - (h - 1 - radius))
            inside = dx * dx + dy * dy <= radius * radius
            cx, cy = x - w / 2, y - h / 2
            disc = cx * cx + cy * cy <= (size * 0.28) ** 2
            if not inside:
                px = (0, 0, 0, 0)
            elif disc:
                px = (min(255, r0 + 90), min(255, g0 + 90), min(255, b0 + 90), 255)
            else:
                shade = int(40 * y / h)
                px = (max(0, r0 - shade), max(0, g0 - shade), max(0, b0 - shade), 255)
            if cgbi:
                rr, gg, bb, aa = px
                rows += bytes((bb * aa // 255, gg * aa // 255, rr * aa // 255, aa))
            else:
                rows += bytes(px)
    ihdr = struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)
    out = b"\x89PNG\r\n\x1a\n"
    if cgbi:
        out += png_chunk(b"CgBI", struct.pack(">I", 0x50002002))
        comp = zlib.compressobj(9, zlib.DEFLATED, -15)
        idat = comp.compress(bytes(rows)) + comp.flush()
    else:
        idat = zlib.compress(bytes(rows), 9)
    out += png_chunk(b"IHDR", ihdr) + png_chunk(b"IDAT", idat) + png_chunk(b"IEND", b"")
    return out


# ---------------------------------------------------------------- UDIF (.dmg)

def mish(first_sector, sector_count, data_offset, chunks):
    head = b"mish" + struct.pack(">IQQQII", 1, first_sector, sector_count, data_offset, 0, 0)
    head += b"\0" * 24
    head += struct.pack(">II", 2, 32) + b"\0" * 128     # checksum: CRC32 style, zeroes
    head += struct.pack(">I", len(chunks))
    body = b"".join(struct.pack(">IIQQQQ", *c) for c in chunks)
    return head + body


def udif(out, signature=None):
    """A UDZO-style image: protective MBR, GPT header, one HFS+ partition holding zero-filled
    and zlib chunks, a licence resource (LPic/TEXT) and an optional code-signature blob."""
    sector = 512
    parts = [
        ("Protective Master Boot Record (MBR : 0)", 0, 1),
        ("GPT Header (Primary GPT Header : 1)", 1, 1),
        ("GPT Partition Data (Primary GPT Table : 2)", 2, 32),
        (" (Apple_Free : 3)", 34, 6),
        ("disk image (Apple_HFS : 4)", 40, 400),
        (" (Apple_Free : 5)", 440, 7),
        ("GPT Partition Data (Backup GPT Table : 6)", 447, 32),
        ("GPT Header (Backup GPT Header : 7)", 479, 1),
    ]
    data = bytearray()
    blkx = []
    for i, (name, start, count) in enumerate(parts):
        raw = bytes([0x48, 0x2B, 0, 4]) * (count * sector // 4) if "Apple_HFS" in name else b"\0" * (count * sector)
        chunks = []
        if "Apple_Free" in name:
            chunks.append((0x00000002, 0, 0, count, len(data), 0))
        elif any(raw):
            comp = zlib.compress(raw, 9)
            chunks.append((0x80000005, 0, 0, count, len(data), len(comp)))
            data += comp
        else:
            chunks.append((0x00000000, 0, 0, count, len(data), 0))
        chunks.append((0xFFFFFFFF, 0, count, 0, len(data), 0))
        blkx.append({"Attributes": "0x0050", "CFName": name, "Name": name, "ID": str(i - 1),
                     "Data": mish(start, count, 0, chunks)})
    licence_text = b"Synthetic licence agreement for Dikiz tests.\rNothing to agree to."
    lpic = struct.pack(">HH", 0, 1) + struct.pack(">HHH", 0, 5000, 0)
    plist = {"resource-fork": {
        "blkx": blkx,
        "plst": [{"Attributes": "0x0050", "Data": b"\0" * 64, "ID": "0", "Name": ""}],
        "LPic": [{"Attributes": "0x0000", "Data": lpic, "ID": "5000", "Name": ""}],
        "TEXT": [{"Attributes": "0x0000", "Data": licence_text, "ID": "5000", "Name": "English SLA"}],
    }}
    xml = plistlib.dumps(plist, fmt=plistlib.FMT_XML, sort_keys=True)
    xml_offset = len(data)
    data += xml
    sig_offset, sig_len = 0, 0
    if signature:
        sig_offset, sig_len = len(data), len(signature)
        data += signature
    sectors = 480
    koly = b"koly" + struct.pack(">III", 4, 512, 1)
    koly += struct.pack(">QQQQQ", 0, 0, xml_offset, 0, 0)          # running, data fork off/len, rsrc off/len
    koly += struct.pack(">II", 1, 1) + bytes(range(16))            # segment number/count, segment id
    koly += struct.pack(">II", 2, 32) + b"\0" * 128               # data fork checksum
    koly += struct.pack(">QQ", xml_offset, len(xml))
    koly += b"\0" * 64 + struct.pack(">QQ", sig_offset, sig_len) + b"\0" * 40   # reserved, code signature (0x128), reserved
    koly += struct.pack(">II", 2, 32) + struct.pack(">I", 0x1234ABCD) + b"\0" * 124   # master checksum
    koly += struct.pack(">IQ", 1, sectors) + b"\0" * 12
    assert len(koly) == 512, len(koly)
    open(out, "wb").write(bytes(data) + koly)


def encrypted(out):
    """'encrcdsa' v2 header followed by noise: what an AES-encrypted image looks like."""
    # version, IV size, mode (5 = CBC), algorithm (AES), key bits, PRNG algorithm (91 = HMAC-SHA1), PRNG key
    # size, UUID, block size, data size, data offset: the field order of real hdiutil images.
    head = b"encrcdsa" + struct.pack(">IIIIIII", 2, 16, 5, 0x80000001, 128, 91, 160) + bytes(range(16))
    head += struct.pack(">IQQ", 512, 8192, 4096)
    body = bytes((i * 131 + 7) & 0xFF for i in range(8192))
    open(out, "wb").write(head + body)


def sparse(out):
    """Sparse image header ('sprs'): version 3, 2048 sectors per band, 8192 total sectors."""
    head = b"sprs" + struct.pack(">IIIII", 3, 2048, 1, 8192, 4096) + b"\0" * 4072
    open(out, "wb").write(head + b"\0" * 2048)


# ---------------------------------------------------------------- ISO 9660 + Joliet

def both16(v):
    return struct.pack("<H", v) + struct.pack(">H", v)


def both32(v):
    return struct.pack("<I", v) + struct.pack(">I", v)


def dir_date():
    return bytes([126, 12, 19, 10, 30, 0, 0])   # 2026-12-19 10:30:00 GMT


def vol_date(s="2026121910300000"):
    return s.encode() + b"\0"


def dir_record(extent, size, flags, ident):
    length = 33 + len(ident)
    if length % 2:
        length += 1
    rec = struct.pack("<BB", length, 0) + both32(extent) + both32(size) + dir_date()
    rec += struct.pack("<BBB", flags, 0, 0) + both16(1) + struct.pack("<B", len(ident)) + ident
    return rec + b"\0" * (length - len(rec))


def iso(out):
    S = 2048
    files = [("README.TXT", b"Hello from a synthetic ISO.\n"), ("DOCS", None)]
    nested = [("NOTES.TXT", b"Nested file.\n")]
    joliet_names = {"README.TXT": "Read Me.txt", "DOCS": "Docs", "NOTES.TXT": "Notes with a long name.txt"}
    # sector layout
    PVD, BOOT, SVD, TERM = 16, 17, 18, 19
    ROOT, DOCS, JROOT, JDOCS, F1, F2, LPT, MPT, JLPT, JMPT = range(20, 30)
    total = 30
    img = bytearray(S * total)

    def put(sec, data):
        img[sec * S: sec * S + len(data)] = data

    def directory(self_sec, parent_sec, entries, joliet):
        recs = dir_record(self_sec, S, 2, b"\0") + dir_record(parent_sec, S, 2, b"\1")
        for name, sec, size, is_dir in entries:
            ident = joliet_names[name].encode("utf-16-be") if joliet else (name.encode() + (b"" if is_dir else b";1"))
            recs += dir_record(sec, size, 2 if is_dir else 0, ident)
        return recs

    put(ROOT, directory(ROOT, ROOT, [("README.TXT", F1, len(files[0][1]), False), ("DOCS", DOCS, S, True)], False))
    put(DOCS, directory(DOCS, ROOT, [("NOTES.TXT", F2, len(nested[0][1]), False)], False))
    put(JROOT, directory(JROOT, JROOT, [("README.TXT", F1, len(files[0][1]), False), ("DOCS", JDOCS, S, True)], True))
    put(JDOCS, directory(JDOCS, JROOT, [("NOTES.TXT", F2, len(nested[0][1]), False)], True))
    put(F1, files[0][1])
    put(F2, nested[0][1])

    def descriptor(kind, joliet):
        d = bytearray(S)
        d[0] = kind
        d[1:6] = b"CD001"
        d[6] = 1
        def text(s, n, j=joliet):
            return (s.encode("utf-16-be") if j else s.encode()).ljust(n, b"\0" if j else b" ")[:n]
        d[8:40] = text("DIKIZ", 32)
        d[40:72] = text("DIKIZ_TEST" if not joliet else "Dikiz Test", 32)
        if joliet:
            d[88:91] = b"%/E"
        d[80:88] = both32(total)
        d[120:124] = both16(1)
        d[124:128] = both16(1)
        d[128:132] = both16(S)
        d[132:140] = both32(10)
        d[140:144] = struct.pack("<I", JLPT if joliet else LPT)
        d[148:152] = struct.pack(">I", JMPT if joliet else MPT)
        d[156:190] = dir_record(JROOT if joliet else ROOT, S, 2, b"\0")
        d[190:318] = text("DIKIZ_FIXTURES", 128)
        d[318:446] = text("DIKIZ", 128)
        d[446:574] = text("SYNTH.PY", 128)
        d[813:830] = vol_date()
        d[830:847] = vol_date()
        d[847:864] = vol_date("0000000000000000")
        d[864:881] = vol_date("0000000000000000")
        d[881] = 1
        return d

    put(PVD, descriptor(1, False))
    put(SVD, descriptor(2, True))
    boot = bytearray(S)
    boot[0] = 0
    boot[1:6] = b"CD001"
    boot[6] = 1
    boot[7:30] = b"EL TORITO SPECIFICATION"
    boot[71:75] = struct.pack("<I", TERM)   # boot catalog sector (left empty)
    put(BOOT, boot)
    term = bytearray(S)
    term[0] = 255
    term[1:6] = b"CD001"
    term[6] = 1
    put(TERM, term)
    open(out, "wb").write(bytes(img))


# ---------------------------------------------------------------- raw disk images

def guid_bytes(s):
    import uuid
    return uuid.UUID(s).bytes_le


def gpt(out):
    S = 512
    total = 160
    img = bytearray(S * total)
    mbr = bytearray(S)
    mbr[446:462] = struct.pack("<BBBBBBBBII", 0, 0, 2, 0, 0xEE, 0xFF, 0xFF, 0xFF, 1, total - 1)
    mbr[510:512] = b"\x55\xaa"
    img[0:S] = mbr
    entries = bytearray(128 * 128)
    parts = [
        ("C12A7328-F81F-11D2-BA4B-00A0C93EC93B", 40, 59, "EFI System Partition"),
        ("7C3457EF-0000-11AA-AA11-00306543ECAC", 60, 99, "Macintosh HD"),
        ("0FC63DAF-8483-4772-8E79-3D69D8477DE4", 100, 120, "linux-root"),
    ]
    for i, (t, first, last, name) in enumerate(parts):
        e = guid_bytes(t) + guid_bytes("00000000-0000-4000-8000-00000000000%d" % (i + 1))
        e += struct.pack("<QQQ", first, last, 0) + name.encode("utf-16-le").ljust(72, b"\0")
        entries[i * 128:(i + 1) * 128] = e
    hdr = b"EFI PART" + struct.pack("<IIII", 0x00010000, 92, 0, 0)
    hdr += struct.pack("<QQQQ", 1, total - 1, 34, total - 34) + guid_bytes("D1C1A5E0-0000-4000-8000-00000000BEEF")
    hdr += struct.pack("<QIII", 2, 128, 128, zlib.crc32(bytes(entries)) & 0xFFFFFFFF)
    crc = zlib.crc32(hdr) & 0xFFFFFFFF
    hdr = hdr[:16] + struct.pack("<I", crc) + hdr[20:]
    img[S:S + len(hdr)] = hdr
    img[2 * S:2 * S + len(entries)] = entries
    open(out, "wb").write(bytes(img))


def mbr(out):
    S = 512
    img = bytearray(S * 64)
    m = bytearray(S)
    m[446:462] = struct.pack("<BBBBBBBBII", 0x80, 0, 0, 0, 0x0C, 0, 0, 0, 8, 24)     # FAT32 LBA, bootable
    m[462:478] = struct.pack("<BBBBBBBBII", 0, 0, 0, 0, 0x83, 0, 0, 0, 32, 32)       # Linux
    m[510:512] = b"\x55\xaa"
    img[0:S] = m
    # A FAT boot sector with a volume label in the first partition, so the card can name it.
    fat = bytearray(S)
    fat[0:3] = b"\xEB\x58\x90"
    fat[3:11] = b"MSWIN4.1"
    fat[71:82] = b"BOOT       "
    fat[82:90] = b"FAT32   "
    fat[510:512] = b"\x55\xaa"
    img[8 * S:9 * S] = fat
    open(out, "wb").write(bytes(img))


def floppy(out):
    """A FAT12 volume without a partition table. Its boot sector ends in 55 AA like an MBR, and the
    boot code fills the place where an MBR keeps its partition entries."""
    S = 512
    img = bytearray(S * 128)
    b = bytearray((i * 37 + 11) & 0xFF for i in range(S))            # "boot code"
    b[0:3] = b"\xEB\x3C\x90"
    b[3:11] = b"MSDOS5.0"
    b[11:36] = struct.pack("<HBHBHHBHHHII", S, 1, 1, 2, 16, 128, 0xF0, 1, 18, 2, 0, 0)
    b[36:62] = struct.pack("<BBBI", 0, 0, 0x29, 0x1234ABCD) + b"DIKIZ TEST " + b"FAT12   "
    b[510:512] = b"\x55\xaa"
    img[0:S] = b
    img[S:S + 3] = img[2 * S:2 * S + 3] = b"\xF0\xFF\xFF"
    open(out, "wb").write(bytes(img))


# ---------------------------------------------------------------- WebAssembly

def uleb(n):
    out = bytearray()
    while True:
        b = n & 0x7F
        n >>= 7
        if n:
            out.append(b | 0x80)
        else:
            out.append(b)
            return bytes(out)


def name(s):
    b = s.encode()
    return uleb(len(b)) + b


def section(sid, payload):
    return bytes([sid]) + uleb(len(payload)) + payload


def wasm(out):
    types = uleb(2) + b"\x60" + uleb(2) + b"\x7f\x7f" + uleb(1) + b"\x7f" + b"\x60" + uleb(1) + b"\x7f" + uleb(0)
    imports = uleb(3)
    imports += name("env") + name("log") + b"\x00" + uleb(1)
    imports += name("env") + name("memory") + b"\x02" + b"\x00" + uleb(1)
    imports += name("wasi_snapshot_preview1") + name("proc_exit") + b"\x00" + uleb(1)
    funcs = uleb(2) + uleb(0) + uleb(0)
    table = uleb(1) + b"\x70" + b"\x00" + uleb(1)
    globals_ = uleb(1) + b"\x7f\x01" + b"\x41" + uleb(1024) + b"\x0b"
    exports = uleb(3) + name("add") + b"\x00" + uleb(2) + name("mul") + b"\x00" + uleb(3) + name("__stack_pointer") + b"\x03" + uleb(0)
    body1 = uleb(0) + b"\x20\x00\x20\x01\x6a\x0b"
    body2 = uleb(0) + b"\x20\x00\x20\x01\x6c\x0b"
    code = uleb(2) + uleb(len(body1)) + body1 + uleb(len(body2)) + body2
    data = uleb(1) + b"\x00\x41" + uleb(16) + b"\x0b" + name("hello dikiz")
    producers = uleb(2)
    producers += name("language") + uleb(1) + name("Rust") + name("1.92.0")
    producers += name("processed-by") + uleb(2) + name("rustc") + name("1.92.0") + name("wasm-bindgen") + name("0.2.105")
    names = name("name") + b"\x01" + uleb(len(uleb(2) + uleb(2) + name("add") + uleb(3) + name("mul"))) + uleb(2) + uleb(2) + name("add") + uleb(3) + name("mul")
    features = name("target_features") + uleb(2) + b"+" + name("mutable-globals") + b"+" + name("sign-ext")
    mod = b"\0asm" + struct.pack("<I", 1)
    mod += section(1, types) + section(2, imports) + section(3, funcs) + section(4, table) + section(6, globals_)
    mod += section(7, exports) + section(10, code) + section(11, data)
    mod += section(0, name("producers") + producers) + section(0, names) + section(0, features)
    open(out, "wb").write(mod)


def component(out):
    """A component (binary format of the component model): one empty core module, an imported
    interface, an exported function, producers and a name."""
    core = b"\0asm" + struct.pack("<I", 1)
    instance_type = uleb(1) + b"\x42" + uleb(0)                                   # (type (instance))
    imports = uleb(1) + b"\x00" + name("wasi:cli/environment@0.2.0") + b"\x05" + uleb(0)
    exports = uleb(1) + b"\x00" + name("run") + b"\x01" + uleb(0) + b"\x00"
    producers = uleb(1) + name("processed-by") + uleb(1) + name("wit-component") + name("0.220.0")
    label = name("demo-component")
    mod = b"\0asm" + struct.pack("<HH", 0x0D, 1)
    mod += section(1, core) + section(7, instance_type) + section(10, imports) + section(11, exports)
    mod += section(0, name("component-name") + b"\x00" + uleb(len(label)) + label)
    mod += section(0, name("producers") + producers)
    open(out, "wb").write(mod)


# ---------------------------------------------------------------- Wallet pass

def localised_pass(out):
    """Unsigned pass whose labels, title and images live in .lproj folders, with formatted fields."""
    import json
    import zipfile
    doc = {
        "formatVersion": 1, "passTypeIdentifier": "pass.works.halil.dikiz.demo", "serialNumber": "DKZ-0002",
        "teamIdentifier": "TESTTEAM01", "organizationName": "Dikiz Air", "description": "BOARDING_DESC", "logoText": "LOGO_TEXT",
        "backgroundColor": "rgb(20, 60, 120)", "foregroundColor": "rgb(255, 255, 255)", "labelColor": "rgb(170, 200, 240)",
        "boardingPass": {
            "transitType": "PKTransitTypeAir",
            "headerFields": [{"key": "gate", "label": "GATE_LABEL", "value": "B12"}],
            "primaryFields": [{"key": "from", "label": "ORIGIN_LABEL", "value": "SFO"}, {"key": "to", "label": "DEST_LABEL", "value": "IST"}],
            "secondaryFields": [{"key": "dep", "label": "DEPARTS_LABEL", "value": "2026-12-24T10:00-08:00", "dateStyle": "PKDateStyleShort",
                                 "timeStyle": "PKDateStyleShort", "ignoresTimeZone": True},
                                {"key": "class", "label": "CLASS_LABEL", "value": "CLASS_VALUE"}],
            "auxiliaryFields": [{"key": "fare", "label": "FARE_LABEL", "value": 1249.5, "currencyCode": "USD"},
                                {"key": "miles", "label": "MILES_LABEL", "value": 10812, "numberStyle": "PKNumberStyleDecimal"}],
        },
    }
    en = {"BOARDING_DESC": "Flight to Istanbul", "LOGO_TEXT": "Dikiz Air", "GATE_LABEL": "GATE", "ORIGIN_LABEL": "SAN FRANCISCO", "DEST_LABEL": "ISTANBUL",
          "DEPARTS_LABEL": "DEPARTS", "CLASS_LABEL": "CLASS", "CLASS_VALUE": "Economy", "FARE_LABEL": "FARE", "MILES_LABEL": "KILOMETRES"}
    tr = dict(en, BOARDING_DESC="İstanbul uçuşu", GATE_LABEL="KAPI", DEPARTS_LABEL="KALKIŞ", CLASS_LABEL="SINIF", CLASS_VALUE="Ekonomi", FARE_LABEL="ÜCRET", MILES_LABEL="KİLOMETRE")

    def strings(d):
        return "/* synthetic */\n" + "".join('"%s" = "%s";\n' % kv for kv in sorted(d.items()))

    files = [("pass.json", json.dumps(doc, indent=1).encode()), ("icon.png", make_png(58, (230, 120, 30))),
             ("en.lproj/pass.strings", strings(en).encode("utf-16")), ("en.lproj/logo.png", make_png(50, (255, 255, 255))),
             ("tr.lproj/pass.strings", strings(tr).encode("utf-8")), ("tr.lproj/logo.png", make_png(50, (255, 200, 60)))]
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
        for n, d in files:
            z.writestr(zipfile.ZipInfo(n, (2026, 12, 19, 10, 30, 0)), d, zipfile.ZIP_DEFLATED)


# ---------------------------------------------------------------- VM appliances

def ova(out, ovf_path):
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w", format=tarfile.USTAR_FORMAT) as tar:
        for arc, payload in [("demo.ovf", open(ovf_path, "rb").read()),
                             ("demo.mf", b"SHA256(demo.ovf)= 00\n"),
                             ("demo-disk1.vmdk", b"KDMV" + b"\0" * 508)]:
            info = tarfile.TarInfo(arc)
            info.size = len(payload)
            info.mtime = 1797000000
            info.uname = info.gname = "dikiz"
            tar.addfile(info, io.BytesIO(payload))
    open(out, "wb").write(buf.getvalue())


def qcow2(out):
    head = b"QFI\xfb" + struct.pack(">IQIIQ", 3, 0, 0, 16, 64 * 1024 * 1024 * 1024)
    open(out, "wb").write(head + b"\0" * (512 - len(head)))


# ---------------------------------------------------------------- xar (.pkg) helpers

def read_xar(path):
    d = open(path, "rb").read()
    magic, hsize, version, clen, ulen, ck = struct.unpack(">4sHHQQI", d[:28])
    assert magic == b"xar!"
    toc = zlib.decompress(d[hsize:hsize + clen]).decode()
    heap = d[hsize + clen:]
    return hsize, version, ck, toc, heap


def write_xar(path, hsize, version, ck, toc, heap):
    comp = zlib.compress(toc.encode(), 9)
    head = struct.pack(">4sHHQQI", b"xar!", 28, version, len(comp), len(toc.encode()), ck)
    open(path, "wb").write(head + comp + heap)


def scrub(toc):
    import re
    toc = re.sub(r"<user>[^<]*</user>", "<user>builder</user>", toc)
    toc = re.sub(r"<group>[^<]*</group>", "<group>staff</group>", toc)
    toc = re.sub(r"<inode>[^<]*</inode>", "<inode>0</inode>", toc)
    toc = re.sub(r"<deviceno>[^<]*</deviceno>", "<deviceno>0</deviceno>", toc)
    toc = re.sub(r"<uid>[^<]*</uid>", "<uid>501</uid>", toc)
    toc = re.sub(r"(time>)\d{4}-\d\d-\d\dT[0-9:]+Z?(</)", r"\g<1>2026-12-19T10:30:00Z\2", toc)
    toc = re.sub(r"<creation-time>[^<]*</creation-time>", "<creation-time>2026-12-19T10:30:00</creation-time>", toc)
    return toc


def scrub_xar(src, dst):
    hsize, version, ck, toc, heap = read_xar(src)
    write_xar(dst, hsize, version, ck, scrub(toc), heap)


def bzip2_xar(src, dst):
    """Re-packs every member as bzip2, the way `xar --compression=bzip2` writes packages."""
    import bz2
    import hashlib
    import re
    hsize, version, ck, toc, heap = read_xar(src)
    new = bytearray(20)                                             # SHA-1 of the compressed TOC, filled in below

    def repack(m):
        block = m.group(0)
        off, length = int(re.search(r"<offset>(\d+)<", block).group(1)), int(re.search(r"<length>(\d+)<", block).group(1))
        raw = heap[off:off + length]
        plain = zlib.decompress(raw) if "application/x-gzip" in block else raw
        packed = bz2.compress(plain)
        block = re.sub(r"<offset>\d+<", "<offset>%d<" % len(new), block)
        block = re.sub(r"<length>\d+<", "<length>%d<" % len(packed), block)
        block = re.sub(r'<encoding style="[^"]*"/>', '<encoding style="application/x-bzip2"/>', block)
        block = re.sub(r"(<archived-checksum[^>]*>)[0-9a-f]+", lambda c: c.group(1) + hashlib.sha1(packed).hexdigest(), block)
        new.extend(packed)
        return block

    toc = re.sub(r"<data>.*?</data>", repack, toc, flags=re.S)
    new[:20] = hashlib.sha1(zlib.compress(toc.encode(), 9)).digest()
    write_xar(dst, hsize, version, ck, toc, bytes(new))


def xar_sign(src, dst, cert_der_path):
    """Adds an RSA <signature> element with a synthetic certificate to the TOC. The signature
    bytes are filler (Dikiz never verifies, it only reports the signer)."""
    import base64
    hsize, version, ck, toc, heap = read_xar(src)
    cert = base64.b64encode(open(cert_der_path, "rb").read()).decode()
    sig_offset = len(heap)
    heap += bytes(256)
    element = ("  <signature-creation-time>788437800.0</signature-creation-time>\n"
               "  <signature style=\"RSA\">\n   <offset>%d</offset>\n   <size>256</size>\n"
               "   <KeyInfo xmlns=\"http://www.w3.org/2000/09/xmldsig#\">\n    <X509Data>\n"
               "     <X509Certificate>%s</X509Certificate>\n    </X509Data>\n   </KeyInfo>\n  </signature>\n"
               % (sig_offset, cert))
    toc = scrub(toc).replace("  <file id=", element + "  <file id=", 1)
    write_xar(dst, hsize, version, ck, toc, heap)


if __name__ == "__main__":
    cmd, args = sys.argv[1], sys.argv[2:]
    if cmd == "png":
        rgb = tuple(int(x) for x in args[2].split(","))
        open(args[0], "wb").write(make_png(int(args[1]), rgb, cgbi=len(args) > 3 and args[3] == "cgbi"))
    elif cmd == "udif":
        sig = open(args[2], "rb").read() if len(args) > 2 and args[1] == "--signature-file" else None
        udif(args[0], sig)
    elif cmd == "encrypted":
        encrypted(args[0])
    elif cmd == "sparse":
        sparse(args[0])
    elif cmd == "iso":
        iso(args[0])
    elif cmd == "gpt":
        gpt(args[0])
    elif cmd == "mbr":
        mbr(args[0])
    elif cmd == "wasm":
        wasm(args[0])
    elif cmd == "ova":
        ova(args[0], args[1])
    elif cmd == "qcow2":
        qcow2(args[0])
    elif cmd == "xar-sign":
        xar_sign(args[0], args[1], args[2])
    elif cmd == "scrub-xar":
        scrub_xar(args[0], args[1])
    elif cmd == "bzip2-xar":
        bzip2_xar(args[0], args[1])
    elif cmd == "floppy":
        floppy(args[0])
    elif cmd == "component":
        component(args[0])
    elif cmd == "localised-pass":
        localised_pass(args[0])
    else:
        sys.exit("unknown command " + cmd)
