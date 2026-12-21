#!/usr/bin/env python3
"""Writes the translators' work list: every string Dikiz shows, and a file per language to fill.

    scripts/l10n-export.py <out dir> [--languages de,fr] [--all]

<out dir>/keys.tsv            key, English, Turkish, context/notes, max width hint (one row per string; plural keys one row
                              per English form)
<out dir>/<code>.strings.todo a strings file per language with every string it has not translated yet, empty values to
                              fill; plural keys pre-split into the forms the language's grammar uses (CLDR). --all writes
                              every string, translated ones with their value.

Keys: "DikizHost:<case>" for the host app (App/Sources/<code>.lproj, Str in Sources/DikizHost/L10n.swift) and
"<Module>:<English key>" for the modules (Sources/<Module>/Resources/l10n). scripts/l10n-merge.py reads the filled files
back. The width hint is the pseudo language's room (English × 1.4, what the fit tests measure); sidebar names have the
sidebar's room.
"""
import argparse
import json
import math
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PKG = ROOT / "Packages" / "DikizKit" / "Sources"
APP = ROOT / "App" / "Sources"
LANGS = ["en", "tr", "id", "cs", "de", "es", "fr", "it", "nl", "pl", "pt-BR", "sv", "vi", "ru", "uk", "hi", "ko", "ja", "zh-Hans", "zh-Hant"]
NEEDED = {  # Core/Localization.swift, PluralCategory.needed(by:)
    **{c: ["other"] for c in ["ja", "ko", "zh-Hans", "zh-Hant", "id", "vi"]},
    **{c: ["one", "many", "other"] for c in ["fr", "pt-BR", "es", "it"]},
    **{c: ["one", "few", "many", "other"] for c in ["cs", "pl", "ru", "uk"]},
}
# A module's keys are also looked up from these modules' sources.
ALSO = {"DesignKit": ["EbookKit"], "Highlight": ["TextCore"]}


def needed(code):
    return NEEDED.get(code, ["one", "other"])


def read_strings(path):
    if not path.exists():
        return {}
    if not path.read_text(encoding="utf-8").strip().replace("/*", "").strip():
        return {}
    out = subprocess.run(["plutil", "-convert", "json", "-o", "-", str(path)], capture_output=True, text=True)
    if out.returncode:
        text = path.read_text(encoding="utf-8")
        if re.fullmatch(r"\s*(/\*.*?\*/\s*)*", text, re.S):
            return {}
        sys.exit(f"{path}: not a strings file: {out.stderr.strip()}")
    return json.loads(out.stdout)


def ordered_keys(path):
    """Keys in file order (plutil loses the order)."""
    keys = []
    for line in path.read_text(encoding="utf-8").splitlines():
        m = re.match(r'\s*"((?:[^"\\]|\\.)*)"\s*=', line)
        if m:
            keys.append(json.loads('"' + m.group(1) + '"'))
    return keys


def escape(s):
    return s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n").replace("\t", "\\t")


def placeholders(s):
    return re.findall(r"%(?:\d+\$)?[-+ #0']*\d*(?:\.\d+)?(?:l|ll|h|q|z|t|j|L)?[@dDiuUxXoOfFeEgGcCsSpaA]", s)


def host_rows():
    """(key, English, Turkish, context, hint) for every Str case."""
    source = (PKG / "DikizHost" / "L10n.swift").read_text(encoding="utf-8").splitlines()
    english = read_strings(APP / "en.lproj" / "Localizable.strings")
    turkish = read_strings(APP / "tr.lproj" / "Localizable.strings")
    where, section = {}, ""
    for i, line in enumerate(source, 1):
        m = re.match(r"\s*//\s*(MARK: )?(.+)$", line)
        if m and not line.strip().startswith("///"):
            section = m.group(2).strip()
        m = re.match(r"\s*case (\w+) = ", line)
        if m:
            where[m.group(1)] = (i, section)
    rows = []
    for key in ordered_keys(APP / "en.lproj" / "Localizable.strings"):
        line, section = where.get(key, (0, ""))
        notes = [f"Packages/DikizKit/Sources/DikizHost/L10n.swift:{line}", f"settings window: {section}" if section else "settings window"]
        en = english[key]
        hint = f"≤ {max(4, math.ceil(len(en) * 1.4))} chars"
        if key.startswith("section"):
            notes.append("sidebar row and pane title")
            hint = "sidebar: ≤ 150 pt at 13 pt semibold (≈ 20 chars)"
        if placeholders(en):
            notes.append("keep the placeholders " + " ".join(placeholders(en)) + " (%1$@ %2$@ may change order)")
        rows.append((f"DikizHost:{key}", en, turkish.get(key, ""), "; ".join(notes), hint))
    return rows


def code_locations(module):
    """English key → first "file:line" that uses it, in the module's sources (and the modules that read its table)."""
    found = {}
    for name in [module] + ALSO.get(module, []):
        for path in sorted((PKG / name).rglob("*.swift")):
            text = path.read_text(encoding="utf-8")
            for m in re.finditer(r'"((?:[^"\\\n]|\\.)*)"', text):
                literal = m.group(1)
                if literal and literal not in found:
                    found[literal] = f"{path.relative_to(ROOT)}:{text.count(chr(10), 0, m.start()) + 1}"
    return found


def unescape_swift(key):
    return key.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")


def module_rows():
    rows = []
    for tables in sorted(PKG.glob("*/Resources/l10n")):
        module = tables.parent.parent.name
        en_path = tables / "en.strings"
        english = read_strings(en_path)
        turkish = read_strings(tables / "tr.strings")
        where = code_locations(module)
        for key in ordered_keys(en_path):
            base, _, form = key.partition("##")
            notes = []
            spot = where.get(unescape_swift(base)) or where.get(base)
            notes.append(spot or f"{module}: looked up by value (a table of names)")
            m = re.search(r" \[([^\]]+)\]$", base)
            if m:
                notes.append(f"the key's “[{m.group(1)}]” only tells same-spelled keys apart; translate “{english[key]}”")
            if form:
                notes.append(f"plural form “{form}” of “{base}”: write the forms your language uses (the .todo lists them)")
            if placeholders(english[key]):
                notes.append("keep the placeholders " + " ".join(placeholders(english[key])))
            hint = f"≤ {max(4, math.ceil(len(english[key]) * 1.4))} chars"
            rows.append((f"{module}:{key}", english[key], turkish.get(key, ""), "; ".join(notes), hint))
    return rows


def todo(code, rows, everything):
    """The .strings.todo text for one language."""
    host_have = read_strings(APP / f"{code}.lproj" / "Localizable.strings")
    module_have = {}
    lines = [f"/* Dikiz strings to translate into {code}. Fill the empty values (keep the keys); a missing or empty value shows",
             f"   in English. Plural keys: the forms {', '.join(needed(code))} ({code}'s grammar, CLDR). Placeholders (%@, %d, %1$@)",
             "   stay; %1$@ and %2$@ may change order. Merge with scripts/l10n-merge.py. Context: keys.tsv. */", ""]
    current = None
    count = 0
    seen_plural = set()
    for key, en, _tr, context, hint in rows:
        module, _, inner = key.partition(":")
        if module != "DikizHost" and module not in module_have:
            module_have[module] = read_strings(PKG / module / "Resources" / "l10n" / f"{code}.strings")
        have = host_have if module == "DikizHost" else module_have[module]
        base, _, form = inner.partition("##")
        targets = [inner]
        if form:
            if (module, base) in seen_plural:
                continue
            seen_plural.add((module, base))
            targets = [f"{base}##{c}" for c in needed(code)]
        for target in targets:
            value = have.get(target, "")
            if value and not everything:
                continue
            if module != current:
                lines += ["", f"/* ==== {module} ==== */", ""]
                current = module
            english = en if not form else rows_by_key.get(f"{module}:{base}##{'one' if target.endswith('##one') else 'other'}", en)
            note = context
            if form:
                category = target.rpartition("##")[2]
                note = re.sub(r"plural form “\w+” of “(.*?)”: [^;]*", lambda m: f"plural “{category}” form of “{m.group(1)}”", context)
            lines.append(f"/* {escape(english)} | {note} | {hint} */")
            lines.append(f'"{escape(module + ":" + target)}" = "{escape(value)}";')
            count += 1
    return "\n".join(lines) + "\n", count


rows_by_key = {}


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("out")
    parser.add_argument("--languages", help="comma-separated codes; default: every language but English")
    parser.add_argument("--all", action="store_true", help="also list translated strings, with their value")
    args = parser.parse_args()
    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    rows = host_rows() + module_rows()
    rows_by_key.update({r[0]: r[1] for r in rows})
    with open(out / "keys.tsv", "w", encoding="utf-8") as f:
        f.write("key\tEnglish\tTurkish\tcontext/notes\tmax width hint\n")
        for row in rows:
            f.write("\t".join(c.replace("\t", "\\t").replace("\n", "\\n") for c in row) + "\n")
    print(f"keys.tsv: {len(rows)} strings ({sum(1 for r in rows if r[0].startswith('DikizHost:'))} host, "
          f"{sum(1 for r in rows if not r[0].startswith('DikizHost:'))} module forms)")
    codes = args.languages.split(",") if args.languages else LANGS[1:]
    for code in codes:
        text, count = todo(code, rows, args.all)
        if count == 0 and not args.all:
            print(f"{code}: complete, no .todo written")
            continue
        (out / f"{code}.strings.todo").write_text(text, encoding="utf-8")
        print(f"{code}.strings.todo: {count} strings")


if __name__ == "__main__":
    main()
