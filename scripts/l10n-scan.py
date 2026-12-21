#!/usr/bin/env python3
# Ported from Zembil 1.0.0 (https://github.com/haliloncen/zembil, tag v1.0.0), preview/scripts/l10n-scan.py.
# Copyright 2026 Halil Öncen. Licensed under the Apache License, Version 2.0 (LICENSES/Apache-2.0.txt). See NOTICE.
# Changed for Dikiz: Dikiz's lookups (L10n.t/f/n, L/LF, Loc.n, PlainStrings, SecretStrings, MDStrings, Str), the
# modules' Resources/l10n tables (every key a call uses must be in en.strings), the app and appex shells, Dikiz's
# dev-only tools, and --check (exit 1) for the gate.
"""Lists the user-visible string literals of Dikiz that are not localised, per module and file, and the lookups whose
key is missing from the module's English table. docs/i18n.md describes the rules.

    scripts/l10n-scan.py [--module MediaKit] [--summary] [--dev] [--check]

Each literal gets its reasons:
    tr    Turkish letters (ç ğ ı ö ş ü İ …): Turkish belongs in the tables (Resources/l10n/tr.strings, tr.lproj)
    ui    a UI place: Text/Button/…, NSTextField, CardView rows and titles, accessibility and tooltip setters,
          title:/label:/subtitle: arguments, header and page calls
    text  reads like a sentence or a label (a capital and a small letter, or several words) outside those places; review

A lookup (`L10n.t("Size")`, `L("Size")`, `L10n.n(n, "%d files")` …) whose key is not in the module's
Resources/l10n/en.strings is listed as `key` (add it to en.strings and tr.strings; docs/i18n.md).

Not listed: text between `// l10n-scan: off` and `// l10n-scan: on`, comments, lookups, log and assertion messages, SF
Symbol and image names, defaults keys, notification names, file-format words given as ids. The tools (gen-catalog,
dikiz-host-tool, dikiz-render, qlthumbs, qlpreviews, CatalogTool) and the generated catalog are dev-only and counted apart
(--dev lists them). Tests are not scanned.

Reviewed literals: scripts/l10n-reviewed.tsv lists the `text` literals a person has read and kept in English on purpose
(technical detail of a parse error, format and product names, identifiers, a specimen pangram), one per line as
`file<TAB>literal`. They are counted, not listed. A new literal that is UI text goes into a string table; a new
technical one is reviewed and added with --write-reviewed.

--check: exit 1 when a `tr` or `ui` literal, a `text` literal not in the reviewed list, or a missing key is listed (the CI
gate and LiteralScanTests). Reviewed entries that no longer occur are reported, not failed.
"""

import argparse
import re
import subprocess
import sys
from collections import defaultdict
from pathlib import Path

TURKISH = re.compile(r"[çğıöşüÇĞİÖŞÜâÂîÎûÛ]")
# Modules and files only developers see: tools, the generated catalog (owner's notes), test support.
DEV_TARGETS = {"gen-catalog", "CatalogTool", "dikiz-host-tool", "dikiz-render", "qlthumbs", "qlpreviews"}
DEV_FILES = {"TypeCatalog/Generated", "RenderKit/Golden.swift"}
# Lookup functions (a literal inside their call is a table key) and the types that own them.
LOOKUP_CALLEES = {"t", "f", "L", "LF", "n", "count"}
LOOKUP_OWNERS = {"L10n", "DataL10n", "Loc", "PlainStrings", "SecretStrings"}
# The host app's string enum: its raw values are the English source of App/Sources/en.lproj.
STRING_TABLE = re.compile(r"DikizHost/L10n\.swift$")
# A module's lookups read another module's table.
TABLE_OF = {"EbookKit": "DesignKit", "TextCore": "Highlight"}

LOOKUP = re.compile(
    r"(?<![\w.])(?:(?:L10n|DataL10n|Loc|PlainStrings|SecretStrings)\.(?:t|f)|L|LF)\($"
    r"|(?<![\w.])(?:L10n|Loc|DataL10n)\.n\([^()]*(?:\([^()]*\))?[^()]*,\s*$"
)
# Inside the string files themselves the lookups are called without their owner: t("…"), f("…"), n(count, "…").
BARE_LOOKUP = re.compile(r"(?<![\w.])(?:t|f)\($|(?<![\w.])(?:n|count)\([^()]*(?:\([^()]*\))?[^()]*,\s*(?:\w+,\s*)?$")
STRING_FILES = re.compile(r"/(L10n|DataL10n|Loc|PlainStrings)\.swift$")
SKIP_CALLS = {
    "print", "debugPrint", "NSLog", "os_log", "fatalError", "precondition", "preconditionFailure", "assert", "assertionFailure",
    "log", "debug", "info", "notice", "error", "fault", "trace", "warning", "Logger", "DikizLog",
    "systemName", "systemImage", "named", "NSImage", "Notification.Name", "NSNotification.Name", "forKey", "forResource",
    "withExtension", "ofType", "forInfoDictionaryKey", "UserDefaults", "suiteName", "URL", "fileURLWithPath", "Selector",
    "NSUserInterfaceItemIdentifier", "identifier", "CFString", "environment", "getenv", "setenv", "Process", "launchPath",
    "arguments", "Bundle", "regex", "Regex", "NSRegularExpression", "pattern", "hasPrefix", "hasSuffix",
    "contains", "split", "components", "replacingOccurrences", "firstIndex", "range", "dateFormat", "fontName", "NSFont",
    "custom", "family", "rawValue", "keyPath", "id", "UTType", "attr", "element", "child", "children", "value", "string",
    "Data", "utf8", "header", "starts", "lastIndex", "appendingPathComponent", "appendingPathExtension", "evaluateJavaScript",
    "callAsyncJavaScript", "Locale", "TimeZone", "NSPredicate", "localizedStandardContains", "fieldValue", "byName",
}
UI_CALLS = {
    "Text", "Label", "Button", "Toggle", "Link", "Menu", "Section", "TextField", "SecureField", "Picker", "LabeledContent",
    "help", "accessibilityLabel", "accessibilityValue", "accessibilityHint", "accessibilityHelp", "accessibilityTitle",
    "setAccessibilityLabel", "setAccessibilityValue", "setAccessibilityHelp", "setAccessibilityTitle", "setAccessibilityRoleDescription",
    "NSMenuItem", "NSMenu", "addItem", "insertItem", "NSButton", "NSTextField", "labelWithString", "wrappingLabelWithString",
    "CardView", "Row", "HeaderChip", "HeaderBanner", "InlineControl", "HeaderSwitch", "SegmentRail", "ClusterButton",
    "ClusterPullDown", "FloatingCluster", "PreviewHeader", "section", "note", "banner", "card", "PlainRow", "Chip",
    "ThumbnailCard", "Part", "Report",
}
UI_LABELS = {
    "title", "label", "text", "message", "subtitle", "body", "caption", "placeholder", "help", "hint", "tooltip", "toolTip",
    "prompt", "headline", "detail", "summary", "reason", "note", "warning", "heading", "facts", "kind",
}
UI_ASSIGN = re.compile(
    r"\.(title|stringValue|toolTip|placeholderString|messageText|informativeText|subtitle|label|attributedTitle|"
    r"accessibilityLabel|accessibilityValue|accessibilityHelp|headline|detail|text|prompt|message|caption|reason|facts)\s*=\s*$")
CASE_LABEL = re.compile(r"(^|[\s,])case\s*$|(^|[\s,])case\s+[^:]*,\s*$")


def literals(text):
    """(line, start offset, end offset, literal text with interpolations as {…}) for every single-line string literal outside
    comments. Multi-line and raw strings are skipped."""
    out = []
    i, n, line = 0, len(text), 1
    depth_comment = 0
    start_of = [0]

    def string_at(i, line):
        content = []
        while i < n:
            c = text[i]
            if c == "\\" and i + 1 < n and text[i + 1] == "(":
                i += 2
                depth = 1
                while i < n and depth:
                    ch = text[i]
                    if ch == '"':
                        inner_start = i
                        i, inner, _ = string_at(i + 1, line)
                        out.append((line + text.count("\n", 0, inner_start) - text.count("\n", 0, start_of[0]), inner_start, i, inner))
                        continue
                    if ch == "(":
                        depth += 1
                    elif ch == ")":
                        depth -= 1
                    i += 1
                content.append("{…}")
                continue
            if c == "\\":
                content.append(text[i:i + 2])
                i += 2
                continue
            if c == '"':
                return i + 1, "".join(content), 0
            if c == "\n":
                return i, "".join(content), 0
            content.append(c)
            i += 1
        return i, "".join(content), 0

    while i < n:
        c = text[i]
        if depth_comment:
            if text.startswith("*/", i):
                depth_comment -= 1
                i += 2
                continue
            if text.startswith("/*", i):
                depth_comment += 1
                i += 2
                continue
            if c == "\n":
                line += 1
            i += 1
            continue
        if text.startswith("//", i):
            end = text.find("\n", i)
            i = n if end < 0 else end
            continue
        if text.startswith("/*", i):
            depth_comment = 1
            i += 2
            continue
        if text.startswith('"""', i):
            end = text.find('"""', i + 3)
            end = n if end < 0 else end + 3
            line += text.count("\n", i, end)
            i = end
            continue
        if c == "#" and i + 1 < n and text[i + 1] == '"':
            end = text.find('"#', i + 2)
            end = n if end < 0 else end + 2
            line += text.count("\n", i, end)
            i = end
            continue
        if c == '"':
            start_of[0] = i
            end, content, _ = string_at(i + 1, line)
            out.append((line, i, end, content))
            line += text.count("\n", i, end)
            i = end
            continue
        if c == "\n":
            line += 1
        i += 1
    return out


def enclosing_call(prefix):
    """The callee and the argument label right before a literal, from the text before it."""
    label = None
    m = re.search(r"([A-Za-z_][A-Za-z0-9_]*)\s*:\s*$", prefix)
    if m:
        label = m.group(1)
    depth = 0
    for j in range(len(prefix) - 1, -1, -1):
        ch = prefix[j]
        if ch in ")]}":
            depth += 1
        elif ch in "([{":
            if depth == 0:
                if ch != "(":
                    return None, label
                m = re.search(r"([A-Za-z_][A-Za-z0-9_.]*)[?!]?\s*$", prefix[:j])
                return (m.group(1) if m else None), label
            depth -= 1
        elif ch in ";\n" and depth == 0 and j < len(prefix) - 200:
            break
    return None, label


def looks_like_text(s):
    plain = s.replace("{…}", " ").strip()
    if len(plain) < 2 or not re.search(r"[^\W\d_]", plain):
        return False
    if re.search(r"https?://|\.swift\b|\.json\b|\.png\b|^[\w.-]+\.[a-z]{2,4}$|^/|^~|\\[nt]$|^%[@dlf]$", plain):
        return False
    if re.fullmatch(r"[a-z0-9_.\-:/]+", plain):  # keys, ids, commands, MIME types
        return False
    if re.fullmatch(r"[A-Za-z]+[A-Z][A-Za-z]*", plain):  # camelCase identifiers
        return False
    if re.fullmatch(r"[A-Z0-9_\-./ ]+", plain):  # acronyms, format names in capitals
        return False
    if plain.startswith("<") or plain.endswith(">"):  # HTML and XML markup
        return False
    words = re.findall(r"[^\W\d_]+", plain)
    return bool(re.search(r"[A-ZÇĞİÖŞÜ][a-zçğıöşü]", plain)) or len(words) >= 2


def classify(text, start, content, call, label):
    reasons = []
    if TURKISH.search(content):
        reasons.append("tr")
    callee = (call or "").split(".")[-1]
    line_start = text.rfind("\n", 0, start) + 1
    before = text[line_start:start]
    if (call in UI_CALLS or callee in UI_CALLS or label in UI_LABELS or UI_ASSIGN.search(before)) and looks_like_text(content):
        reasons.append("ui")
    if not reasons and looks_like_text(content):
        reasons.append("text")
    return reasons


def skipped(text, start, end, content, call, label):
    line_start = text.rfind("\n", 0, start) + 1
    callee = (call or "").split(".")[-1]
    if LOOKUP.search(text[max(0, start - 200):start]):
        return "localised"
    if label in {"systemName", "systemImage", "symbol", "symbolName", "image", "forKey", "named", "identifier", "id", "key", "comment",
                 "table", "forResource", "withExtension", "subdirectory", "uti", "type", "conformingTo", "filenameExtension"}:
        return "skip"
    if call in SKIP_CALLS or callee in SKIP_CALLS:
        return "skip"
    if re.search(r"\b(DikizLog\.\w+|print|debugPrint|NSLog|fatalError|precondition|preconditionFailure|assert|assertionFailure)\s*\(",
                 text[line_start:start]):
        return "skip"
    if re.search(r"[=!]=\s*$", text[line_start:start]) or re.match(r"\s*[=!]=", text[end:end + 4]):
        return "skip"  # comparisons
    if CASE_LABEL.search(text[line_start:start]):
        return "skip"  # switch cases: stored values
    if re.match(r'\s*:', text[end:end + 4]) and not label and re.search(r'(^|[\[,])\s*$', text[max(0, start - 200):start]):
        return "skip"  # dictionary keys (not the first branch of a ternary)
    if not re.search(r"[^\W\d_]", content.replace("{…}", "")):
        return "skip"
    if re.fullmatch(r"#[0-9A-Fa-f]{3,8}", content) or re.search(r"\w=\{…\}", content):
        return "skip"
    return None


def english_keys(sources, module):
    """Keys of a module's English table (plural keys without their ##form)."""
    table = sources / TABLE_OF.get(module, module) / "Resources" / "l10n" / "en.strings"
    if not table.exists():
        return None
    out = subprocess.run(["plutil", "-convert", "json", "-o", "-", str(table)], capture_output=True, text=True)
    if out.returncode:
        return set()
    import json
    return {k.split("##")[0] for k in json.loads(out.stdout)}


def unescape(raw):
    """A Swift literal's escapes → the text."""
    return re.sub(r'\\u\{([0-9A-Fa-f]+)\}|\\(.)',
                  lambda m: chr(int(m.group(1), 16)) if m.group(1) else {"n": "\n", "t": "\t", "0": "\0"}.get(m.group(2), m.group(2)), raw)


def lookup_keys(text):
    """(line, key) of every lookup with a literal key."""
    out = []
    for line, start, end, content in literals(text):
        if LOOKUP.search(text[max(0, start - 200):start]) and "{…}" not in content:
            out.append((line, unescape(content)))
    return out


def scan(root, only=None):
    results = defaultdict(lambda: defaultdict(list))  # module -> file -> [(line, reasons, where, literal)]
    localised = defaultdict(int)
    missing = defaultdict(list)  # module -> [(file, line, key)]
    sources = root / "Packages/DikizKit/Sources"
    roots = [(sources, None)] + [(p, "App") for p in [root / "App/Sources"]] + [(p, "Extensions") for p in sorted((root / "Extensions").glob("*/Sources"))]
    tables = {}
    for base, group in roots:
        for path in sorted(base.rglob("*.swift")):
            rel = path.relative_to(base)
            module = rel.parts[0] if group is None else f"{group}/{path.relative_to(root).parts[1]}" if group == "Extensions" else "App"
            if only and module != only:
                continue
            text = path.read_text(encoding="utf-8")
            quiet = [(m.start(), text.find("l10n-scan: on", m.end()) % (len(text) + 1)) for m in re.finditer(r"l10n-scan: off", text)]
            display = str(path.relative_to(root))
            if group is None and module not in tables:
                tables[module] = english_keys(sources, module)
            keys = tables.get(module) if group is None else None
            for line, start, end, content in literals(text):
                if any(a <= start < (b if b > a else len(text)) for a, b in quiet):
                    continue
                prefix = text[max(0, start - 400):start]
                if STRING_TABLE.search(display) and re.search(r"^\s*case \w+ = $", text[text.rfind("\n", 0, start) + 1:start]):
                    localised[module] += 1  # the host app's English source (enum Str)
                    continue
                call, label = enclosing_call(prefix)
                callee = (call or "").split(".")[-1]
                near = text[max(0, start - 200):start]
                bare = STRING_FILES.search(display) is not None
                lookup = LOOKUP.search(near) or (bare and BARE_LOOKUP.search(near)) or label == "en" or (
                    callee in LOOKUP_CALLEES and (call.split(".")[0] in LOOKUP_OWNERS or (bare and call == callee) or call in ("L", "LF")))
                compared = re.search(r"[=!]=\s*$", near) or re.match(r"\s*[=!]=", text[end:end + 4])
                if lookup and not compared:
                    localised[module] += 1
                    key = unescape(content)
                    if keys is not None and "{…}" not in content and re.search(r"[^\W\d_]", key) and key not in keys:
                        missing[module].append((display, line, key))
                    continue
                if keys is not None and unescape(content) in keys:
                    localised[module] += 1  # a table key looked up later (a list of names, a dictionary's values)
                    continue
                why = skipped(text, start, end, content, call, label)
                if why:
                    if TURKISH.search(content):
                        results[module][display].append((line, ["tr"], call or "", content))
                    continue
                reasons = classify(text, start, content, call, label)
                if not reasons:
                    continue
                where = f"{call}({label + ':' if label else ''})" if call else (f"{label}:" if label else "")
                results[module][display].append((line, reasons, where, content))
    return results, localised, missing


def is_dev(module, file):
    return module in DEV_TARGETS or any(d in file for d in DEV_FILES)


def head(root):
    try:
        return subprocess.run(["git", "-C", str(root), "rev-parse", "--short", "HEAD"], capture_output=True, text=True).stdout.strip()
    except OSError:
        return "?"


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--root", help="the repository; default: this script's")
    parser.add_argument("--module", help="only this module")
    parser.add_argument("--summary", action="store_true", help="counts only")
    parser.add_argument("--dev", action="store_true", help="also list the dev-only files")
    parser.add_argument("--check", action="store_true", help="exit 1 when anything shipped and not reviewed is listed")
    parser.add_argument("--write-reviewed", action="store_true",
                        help="write every shipped `text` literal to scripts/l10n-reviewed.tsv (after reading them)")
    args = parser.parse_args()
    root = Path(args.root).resolve() if args.root else Path(__file__).resolve().parent.parent
    results, localised, missing = scan(root, args.module)
    reviewed_path = root / "scripts" / "l10n-reviewed.tsv"
    if args.write_reviewed:
        rows = sorted({(f, content) for m, files in results.items() for f, entries in files.items() if not is_dev(m, f)
                       for _, reasons, _, content in entries if reasons == ["text"]})
        header = ("# Literals reviewed and kept in English on purpose (scripts/l10n-scan.py): technical detail, names, ids.\n"
                  "# file<TAB>literal ({…} stands for an interpolation). Regenerate with --write-reviewed after reading the list.\n")
        reviewed_path.write_text(header + "".join(f"{f}\t{c}\n" for f, c in rows), encoding="utf-8")
        print(f"wrote {len(rows)} reviewed literals to {reviewed_path}")
        return 0
    reviewed = set()
    if reviewed_path.exists():
        for line in reviewed_path.read_text(encoding="utf-8").splitlines():
            if line and not line.startswith("#") and "\t" in line:
                f, c = line.split("\t", 1)
                reviewed.add((f, c))
    seen_reviewed = set()
    for m, files in results.items():
        for f, entries in files.items():
            kept = []
            for e in entries:
                if e[1] == ["text"] and (f, e[3]) in reviewed:
                    seen_reviewed.add((f, e[3]))
                    continue
                kept.append(e)
            files[f] = kept

    def counts(entries):
        c = defaultdict(int)
        for _, reasons, _, _ in entries:
            c["all"] += 1
            for r in reasons:
                c[r] += 1
        return c

    shipped = {m: {f: e for f, e in files.items() if not is_dev(m, f)} for m, files in results.items()}
    dev = {m: {f: e for f, e in files.items() if is_dev(m, f)} for m, files in results.items()}

    print(f"Dikiz l10n scan · HEAD {head(root)} · {root}")
    print("Literals not localised. tr: Turkish letters · ui: UI place · text: reads like text (review) · key: lookup key not in en.strings.")
    print()
    print(f"{'module':<22}{'literals':>9}{'tr':>6}{'ui':>6}{'text':>6}{'key':>6}{'files':>7}{'localised':>11}")
    total = defaultdict(int)
    for module in sorted(set(shipped) | set(localised) | set(missing)):
        if module in DEV_TARGETS:
            continue
        files = shipped.get(module, {})
        entries = [e for f in files.values() for e in f]
        c = counts(entries)
        keys = len(missing.get(module, []))
        if not entries and not localised.get(module) and not keys:
            continue
        n_files = sum(1 for f in files.values() if f)
        print(f"{module:<22}{c['all']:>9}{c['tr']:>6}{c['ui']:>6}{c['text']:>6}{keys:>6}{n_files:>7}{localised.get(module, 0):>11}")
        for k in ("all", "tr", "ui", "text"):
            total[k] += c[k]
        total["key"] += keys
        total["files"] += n_files
        total["localised"] += localised.get(module, 0)
    print(f"{'total':<22}{total['all']:>9}{total['tr']:>6}{total['ui']:>6}{total['text']:>6}{total['key']:>6}{total['files']:>7}{total['localised']:>11}")
    dev_entries = [(m, e) for m, files in dev.items() for f in files.values() for e in f]
    if dev_entries:
        per = defaultdict(int)
        for m, _ in dev_entries:
            per[m] += 1
        print()
        print("dev-only (tools, generated catalog; not shipped as UI): " + ", ".join(f"{m} {n}" for m, n in sorted(per.items())))

    failed = total["all"] + total["key"] > 0
    if not args.summary:
        lists = [shipped] + ([dev] if args.dev else [])
        for group in lists:
            for module in sorted(group):
                files = {f: e for f, e in group[module].items() if e}
                if not files:
                    continue
                print()
                print(f"== {module} ({sum(len(e) for e in files.values())})")
                for file in sorted(files):
                    print(f"-- {file} ({len(files[file])})")
                    for line, reasons, where, content in files[file]:
                        shown = content if len(content) <= 90 else content[:87] + "…"
                        print(f"  {line:>5}  {','.join(reasons):<8} {where:<34} \"{shown}\"")
        for module in sorted(missing):
            if module in DEV_TARGETS or not missing[module]:
                continue
            print()
            print(f"== {module}: lookup keys not in en.strings ({len(missing[module])})")
            for file, line, key in missing[module]:
                print(f"  {file}:{line}  \"{key}\"")
    stale = sorted(reviewed - seen_reviewed) if not args.module else []
    print()
    print(f"reviewed and kept in English: {len(seen_reviewed)} (scripts/l10n-reviewed.tsv)"
          + (f"; {len(stale)} reviewed entries no longer occur" if stale else ""))
    if args.check:
        print()
        print("l10n scan: " + ("FAILED" if failed else "OK") + f" ({total['all']} literals, {total['key']} missing keys)")
        return 1 if failed else 0
    return 0


if __name__ == "__main__":
    sys.exit(main())
