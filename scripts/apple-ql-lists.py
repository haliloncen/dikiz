#!/usr/bin/python3 -I
"""Print Apple's Quick Look type lists from the RUNNING macOS (read-only).

    python3 -I scripts/apple-ql-lists.py            # print the lists
    python3 -I scripts/apple-ql-lists.py --check    # compare with AppleQuickLookLists.swift, exit 1 on a difference
    python3 -I scripts/apple-ql-lists.py --json     # the same lists as JSON

Sources (nothing is changed, Quick Look is not triggered):
  - +[QLUTIManager internallyClaimedTypes], claimedAVTypes, typesForWhichExternalGeneratorsArePreferred,
    textGeneratorSupportedTypes: pure class getters in QuickLookSupport.framework, called through the objc
    runtime in this process.
  - QLSupportedContentTypes of Apple's ExtensionKit thumbnail extensions (/System/Library/ExtensionKit/Extensions,
    extension point com.apple.quicklook.thumbnail.secure) and of the Hydra 3D extensions.
The forbidden thumbnail extension list lives in a Swift Set inside QuickLookThumbnailingDaemon and cannot be
read this way; it is printed for reference from Packages/DikizKit/Sources/TypeCatalog/ThumbnailAgentRules.swift
(the one copy the catalog validator and AppleQuickLookLists share).

Run after every macOS update; when --check reports a difference, update
Packages/DikizKit/Sources/DikizHost/AppleQuickLookLists.swift (and its `system` line) and the predictor tests.
"""
import ctypes
import ctypes.util
import json
import os
import plistlib
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SWIFT = os.path.join(ROOT, "Packages/DikizKit/Sources/DikizHost/AppleQuickLookLists.swift")
FORBIDDEN_SWIFT = os.path.join(ROOT, "Packages/DikizKit/Sources/TypeCatalog/ThumbnailAgentRules.swift")
QL_SUPPORT = "/System/Library/PrivateFrameworks/QuickLookSupport.framework/QuickLookSupport"
EXTENSIONKIT = "/System/Library/ExtensionKit/Extensions"
HYDRA = "/System/Library/PrivateFrameworks/Hydra.framework/Plugins"

# Swift property -> QLUTIManager class method
OBJC_LISTS = {
    "internallyClaimedTypes": "internallyClaimedTypes",
    "claimedAVTypes": "claimedAVTypes",
    "externalGeneratorsPreferred": "typesForWhichExternalGeneratorsArePreferred",
    "textGeneratorTypes": "textGeneratorSupportedTypes",
}


def objc_lists():
    objc = ctypes.cdll.LoadLibrary(ctypes.util.find_library("objc"))
    ctypes.cdll.LoadLibrary("/System/Library/Frameworks/Foundation.framework/Foundation")
    ctypes.cdll.LoadLibrary(QL_SUPPORT)
    objc.objc_getClass.restype = ctypes.c_void_p
    objc.objc_getClass.argtypes = [ctypes.c_char_p]
    objc.sel_registerName.restype = ctypes.c_void_p
    objc.sel_registerName.argtypes = [ctypes.c_char_p]
    send = objc.objc_msgSend

    def msg(obj, sel, *args, restype=ctypes.c_void_p, argtypes=()):
        send.restype = restype
        send.argtypes = [ctypes.c_void_p, ctypes.c_void_p] + list(argtypes)
        return send(obj, objc.sel_registerName(sel), *args)

    def strings(collection):
        if not collection:
            return []
        if msg(collection, b"respondsToSelector:", objc.sel_registerName(b"allObjects"),
               restype=ctypes.c_bool, argtypes=[ctypes.c_void_p]):
            collection = msg(collection, b"allObjects")
        n = msg(collection, b"count", restype=ctypes.c_ulong)
        out = []
        for i in range(n):
            item = msg(collection, b"objectAtIndex:", i, argtypes=[ctypes.c_ulong])
            s = msg(item, b"description")
            out.append(ctypes.c_char_p(msg(s, b"UTF8String", restype=ctypes.c_void_p)).value.decode())
        return sorted(out)

    cls = objc.objc_getClass(b"QLUTIManager")
    if not cls:
        sys.exit("QLUTIManager not found in " + QL_SUPPORT)
    result = {}
    for prop, sel in OBJC_LISTS.items():
        if not msg(cls, b"respondsToSelector:", objc.sel_registerName(sel.encode()),
                   restype=ctypes.c_bool, argtypes=[ctypes.c_void_p]):
            result[prop] = None  # selector gone in this macOS
            continue
        result[prop] = strings(msg(cls, sel.encode()))
    return result


def appex_facts(path):
    try:
        with open(os.path.join(path, "Contents/Info.plist"), "rb") as f:
            p = plistlib.load(f)
    except Exception:  # unreadable or malformed plist (some system plists are not valid XML)
        return None
    ns = p.get("NSExtension") or {}
    ex = p.get("EXAppExtensionAttributes") or {}
    point = ns.get("NSExtensionPointIdentifier") or ex.get("EXExtensionPointIdentifier") or ""
    types = (ns.get("NSExtensionAttributes") or {}).get("QLSupportedContentTypes") or ex.get("QLSupportedContentTypes") or []
    return p.get("CFBundleIdentifier"), point, list(types)


def thumbnail_extensions():
    out = {}
    for name in sorted(os.listdir(EXTENSIONKIT)) if os.path.isdir(EXTENSIONKIT) else []:
        if not name.endswith(".appex"):
            continue
        f = appex_facts(os.path.join(EXTENSIONKIT, name))
        if f and f[0] and f[1].startswith("com.apple.quicklook.thumbnail"):
            out[f[0]] = f[2]
    return out


def hydra():
    out = {}
    for name in sorted(os.listdir(HYDRA)) if os.path.isdir(HYDRA) else []:
        f = appex_facts(os.path.join(HYDRA, name)) if name.endswith(".appex") else None
        if f and f[0] and f[1].startswith("com.apple.quicklook"):
            out[f[0]] = f[2]
    return out


def read_system():
    lists = objc_lists()
    lists["secureThumbnailClaims"] = thumbnail_extensions()
    h = hydra()
    lists["hydraTypes"] = sorted(set(t for types in h.values() for t in types))
    lists["hydraExtensions"] = sorted(h)
    return lists


def swift_block(src, label):
    """Text between the brackets after `label: [` inside `static let macOS...`."""
    start = src.find("static let macOS")
    i = src.find(label + ": [", start)
    if i < 0:
        return None
    i = src.index("[", i)
    depth = 0
    for j in range(i, len(src)):
        if src[j] == "[":
            depth += 1
        elif src[j] == "]":
            depth -= 1
            if depth == 0:
                return src[i + 1:j]
    return None


def read_swift():
    with open(SWIFT, encoding="utf-8") as f:
        src = f.read()
    lists = {}
    for prop in list(OBJC_LISTS) + ["hydraTypes"]:
        block = swift_block(src, prop)
        lists[prop] = sorted(re.findall(r'"([^"]+)"', block)) if block is not None else None
    with open(FORBIDDEN_SWIFT, encoding="utf-8") as f:
        m = re.search(r"forbiddenExtensions: Set<String> = \[(.*?)\]", f.read(), re.S)
    lists["thirdPartyThumbnailForbiddenExtensions"] = sorted(re.findall(r'"([^"]+)"', m.group(1))) if m else None
    block = swift_block(src, "secureThumbnailClaims") or ""
    claims = {}
    for key, body in re.findall(r'"([^"]+)"\s*:\s*\[([^\]]*)\]', block):
        claims[key] = re.findall(r'"([^"]+)"', body)
    lists["secureThumbnailClaims"] = claims
    m = re.search(r'system:\s*"([^"]+)"', src)
    lists["system"] = m.group(1) if m else "?"
    return lists


def os_version():
    try:
        return subprocess.run(["/usr/bin/sw_vers", "-productVersion"], capture_output=True, text=True, timeout=10).stdout.strip()
    except (OSError, subprocess.SubprocessError):
        return "?"


def diff(name, ours, theirs):
    if ours is None or theirs is None:
        return ["%s: %s" % (name, "selector missing on this system" if theirs is None else "not in the Swift file")]
    a, b = set(ours), set(theirs)
    out = []
    if b - a:
        out.append("%s: new on this system: %s" % (name, ", ".join(sorted(b - a))))
    if a - b:
        out.append("%s: gone from this system: %s" % (name, ", ".join(sorted(a - b))))
    return out


def main(argv):
    system = read_system()
    if "--json" in argv:
        print(json.dumps(system, indent=1, sort_keys=True))
        return 0
    if "--check" not in argv:
        print("# macOS %s" % os_version())
        for key in list(OBJC_LISTS) + ["hydraTypes", "hydraExtensions"]:
            values = system[key]
            print("== %s (%s)" % (key, "missing" if values is None else len(values)))
            for v in values or []:
                print("  " + v)
        print("== secureThumbnailClaims (%d extensions)" % len(system["secureThumbnailClaims"]))
        for ext, types in sorted(system["secureThumbnailClaims"].items()):
            print("  %s: %s" % (ext, ", ".join(types)))
        print("== thirdPartyThumbnailForbiddenExtensions (from ThumbnailAgentRules.swift; not readable from a script)")
        print("  " + " ".join(read_swift()["thirdPartyThumbnailForbiddenExtensions"] or []))
        return 0
    swift = read_swift()
    problems = []
    for key in list(OBJC_LISTS) + ["hydraTypes"]:
        problems += diff(key, swift[key], system[key])
    ours, theirs = swift["secureThumbnailClaims"], system["secureThumbnailClaims"]
    for ext in sorted(set(ours) | set(theirs)):
        problems += diff("secureThumbnailClaims[%s]" % ext, ours.get(ext), theirs.get(ext))
    print("AppleQuickLookLists.swift: %s; this Mac: macOS %s" % (swift["system"], os_version()))
    for p in problems:
        print(p)
    print("same" if not problems else "%d difference(s): update AppleQuickLookLists.swift" % len(problems))
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
