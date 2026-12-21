#!/usr/bin/env python3
"""Puts the committed Packages/DikizKit/Package.resolved back after xcodebuild (scripts/build.sh, build-app.sh).

    scripts/keep-package-resolved.py <saved copy> <Package.resolved> <project.yml>

xcodebuild resolves the Xcode project's whole package graph, DikizKit's dependencies and the project's own packages
(Sparkle, project.yml `packages:` with a `url:`), and writes that graph into DikizKit's Package.resolved: the project's
pins added and the graph's originHash. SwiftPM (swift build, swift test, a fresh checkout's resolve) drops those pins
again and writes a hash of its own, so committing either side makes the other tool dirty the tree. When the only
differences are the originHash and pins of the project's own packages, the saved (committed) file goes back and the
script says so (exit 0). Any other change, a pin of DikizKit's own that moved, is left in place for review (exit 1).
Nothing changed: silent, exit 0. docs/architecture.md, "Build and registration".
"""
import json
import re
import shutil
import sys


def identity(url: str) -> str:
    """SwiftPM's identity of a package URL: its last path component, lowercased, without .git."""
    name = url.rstrip("/").rsplit("/", 1)[-1]
    return (name[:-4] if name.endswith(".git") else name).lower()


def main() -> int:
    if len(sys.argv) != 4:
        print(__doc__.strip().splitlines()[2].strip(), file=sys.stderr)
        return 2
    saved_path, current_path, project_path = sys.argv[1:]
    with open(saved_path, "rb") as f:
        saved_bytes = f.read()
    with open(current_path, "rb") as f:
        current_bytes = f.read()
    if saved_bytes == current_bytes:
        return 0
    saved, current = json.loads(saved_bytes), json.loads(current_bytes)
    with open(project_path, encoding="utf-8") as f:
        project = {identity(u) for u in re.findall(r"^\s+url:\s*\"?([^\s\"]+)", f.read(), re.M)}

    def pins(d: dict, drop: set) -> list:
        return sorted((p for p in d.get("pins", []) if p.get("identity") not in drop), key=lambda p: p.get("identity", ""))

    own = {p.get("identity") for p in saved.get("pins", [])}
    added = {p.get("identity") for p in current.get("pins", [])} - own
    rest_same = {k: v for k, v in saved.items() if k not in ("originHash", "pins")} == \
                {k: v for k, v in current.items() if k not in ("originHash", "pins")}
    if added <= project and pins(current, added) == pins(saved, set()) and rest_same:
        shown = current.get("originHash", "")[:12]
        extra = f", added {', '.join(sorted(added))}" if added else ""
        print(f"note: xcodebuild rewrote Package.resolved (originHash {shown}…{extra}); kept the committed file")
        shutil.copyfile(saved_path, current_path)
        return 0
    print("warning: xcodebuild changed the pins of DikizKit's own packages in Packages/DikizKit/Package.resolved; "
          "review and commit them", file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main())
