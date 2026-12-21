#!/usr/bin/env python3
"""Merges translators' files (from scripts/l10n-export.py) into Dikiz's string tables.

    scripts/l10n-merge.py <code>.strings.todo [...] [--check]

A file's name gives its language ("de.strings.todo" → de). Every non-empty value goes to its table: "DikizHost:<case>" to
App/Sources/<code>.lproj/Localizable.strings, "<Module>:<key>" to Packages/DikizKit/Sources/<Module>/Resources/l10n/
<code>.strings. A key English does not have, a plural form the language does not use, or placeholders that differ from
English stop the merge (nothing is written); --check only reports. Values already in a table and not in the file stay.
Afterwards: swift test (TranslationCoverageTests, the fit tests) shows what is left and what does not fit.
"""
import argparse
import importlib.util
import re
import sys
from pathlib import Path

sys.dont_write_bytecode = True  # no __pycache__ beside the scripts

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("l10n_export", HERE / "l10n-export.py")
export = importlib.util.module_from_spec(spec)
spec.loader.exec_module(export)

PKG, APP = export.PKG, export.APP


def kinds(s):
    """Placeholders by argument: "1:@", "2:d" (a %1$@ and a %@ in first place are the same)."""
    out, nxt = [], 1
    for m in re.finditer(r"%(?:(\d+)\$)?[-+ #0']*\d*(?:\.\d+)?(?:l|ll|h|q|z|t|j|L)?([@dDiuUxXoOfFeEgGcCsSpaA])", s):
        index = int(m.group(1)) if m.group(1) else nxt
        if not m.group(1):
            nxt += 1
        kind = m.group(2)
        kind = "d" if kind in "dDiuUxXoOc" else "f" if kind in "fFeEgGaA" else kind
        out.append(f"{index}:{kind}")
    return sorted(out)


def write_table(path, header, order, values):
    lines = [f"/* {header} */", ""]
    for key in order:
        if values.get(key):
            lines.append(f'"{export.escape(key)}" = "{export.escape(values[key])}";')
    path.write_text("\n".join(lines) + "\n", encoding="utf-8")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("files", nargs="+")
    parser.add_argument("--check", action="store_true", help="report only, write nothing")
    args = parser.parse_args()
    host_english = export.read_strings(APP / "en.lproj" / "Localizable.strings")
    problems, plans = [], []
    for name in args.files:
        path = Path(name)
        code = path.name.split(".")[0]
        if code not in export.LANGS or code == "en":
            problems.append(f"{path}: {code} is not one of Dikiz's languages")
            continue
        filled = {k: v for k, v in export.read_strings(path).items() if v.strip()}
        forms = set(export.needed(code))
        updates = {}
        for key, value in filled.items():
            module, _, inner = key.partition(":")
            if module == "DikizHost":
                english = host_english.get(inner)
                if english is None:
                    problems.append(f"{path}: {key}: not a host string")
                    continue
            else:
                en = export.read_strings(PKG / module / "Resources" / "l10n" / "en.strings")
                base, _, form = inner.partition("##")
                if form:
                    english = en.get(f"{base}##other")
                    if english is None:
                        problems.append(f"{path}: {key}: not a plural key of {module}")
                        continue
                    if form not in forms:
                        problems.append(f"{path}: {key}: {code} has no “{form}” form (it uses {', '.join(sorted(forms))})")
                        continue
                    if form != "other" and set(kinds(value)) <= set(kinds(english)):
                        updates.setdefault(module, {})[inner] = value
                        continue
                else:
                    english = en.get(inner)
                    if english is None:
                        problems.append(f"{path}: {key}: not a key of {module}")
                        continue
            if kinds(value) != kinds(english):
                problems.append(f"{path}: {key}: placeholders {kinds(value)} differ from English {kinds(english)}")
                continue
            updates.setdefault(module, {})[inner] = value
        plans.append((code, updates))
    for p in problems:
        print(p)
    if problems:
        print(f"{len(problems)} problems; nothing written")
        return 1
    for code, updates in plans:
        for module, values in sorted(updates.items()):
            if module == "DikizHost":
                path = APP / f"{code}.lproj" / "Localizable.strings"
                order = export.ordered_keys(APP / "en.lproj" / "Localizable.strings")
                header = (f"Dikiz host app: {code}. Filled by scripts/l10n-merge.py from the translators' files (keys: the case "
                          "names of Str, DikizHost/L10n.swift); a missing key shows in English.")
            else:
                tables = PKG / module / "Resources" / "l10n"
                path = tables / f"{code}.strings"
                order = []
                for key in export.ordered_keys(tables / "en.strings"):
                    base, _, form = key.partition("##")
                    if not form:
                        order.append(key)
                    elif form == "one":
                        order += [f"{base}##{c}" for c in export.needed(code)]
                header = (f"{module}: {code}. Filled by scripts/l10n-merge.py from the translators' files; a missing key shows "
                          "in English.")
            current = export.read_strings(path)
            merged = {**current, **values}
            print(f"{code} {module}: {len(values)} merged, {len(merged)} in the table" + (" (check only)" if args.check else ""))
            if not args.check:
                write_table(path, header, order, merged)
    return 0


if __name__ == "__main__":
    sys.exit(main())
