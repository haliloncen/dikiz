#!/usr/bin/env python3
"""Dikiz's Sparkle appcast (docs/ci.md, "Where the appcast lives"), for release.sh and verify-release.sh.
Adapted from Zembil (preview/scripts/appcast.py).

    appcast.py add FEED --version 1.0.0 --build 202612200130 --url URL --length N --signature SIG [options]
    appcast.py newest FEED            prints "BUILD COMMIT" of the newest item (nothing for an empty or missing feed)
    appcast.py top FEED               prints the newest item as JSON (version, build, url, length, signature,
                                      minimumSystemVersion, items, newestFirst) for verify-release.sh; exit 1 without
    appcast.py markdown FILE          prints the release notes of FILE as HTML
    appcast.py brew-macos 26.0        prints Homebrew's symbol of that macOS (:tahoe) for the cask's depends_on

`add` puts the item in the feed (the same build replaces its older self), keeps the newest first and at most --keep of
them. The enclosure is the release's DMG: Dikiz updates from the same notarized, stapled disk image people download.
--min-system is the app's LSMinimumSystemVersion (release.sh reads it from the built app); without it the item names
none. Only the standard library: the scripts run on a bare Mac and on the ubuntu runner.
"""

import argparse
import email.utils
import html
import json
import re
import time
import xml.etree.ElementTree as ET
from pathlib import Path

SPARKLE = "http://www.andymatuschak.org/xml-namespaces/sparkle"
DC = "http://purl.org/dc/elements/1.1/"
# Dikiz's own notes in the feed; Sparkle ignores elements it does not know.
DIKIZ = "https://dikiz.halil.works/xml/appcast"
ET.register_namespace("sparkle", SPARKLE)
ET.register_namespace("dc", DC)
ET.register_namespace("dikiz", DIKIZ)


def sp(name):
    return f"{{{SPARKLE}}}{name}"


def dk(name):
    return f"{{{DIKIZ}}}{name}"


def build_of(item):
    enclosure = item.find("enclosure")
    text = item.findtext(sp("version")) or (enclosure.get(sp("version"), "0") if enclosure is not None else "0")
    return int(text) if text.strip().isdigit() else 0


def read(feed: Path, title: str, link: str):
    if feed.exists() and feed.stat().st_size > 0:
        root = ET.parse(feed).getroot()
        channel = root.find("channel")
        if root.tag != "rss" or channel is None:
            raise SystemExit(f"appcast: {feed} is not an RSS feed")
        return root, channel
    root = ET.Element("rss", {"version": "2.0"})
    channel = ET.SubElement(root, "channel")
    ET.SubElement(channel, "title").text = title
    ET.SubElement(channel, "link").text = link
    ET.SubElement(channel, "description").text = f"{title} updates"
    ET.SubElement(channel, "language").text = "en"
    return root, channel


def write(root, feed: Path):
    ET.indent(root, space="  ")
    data = ET.tostring(root, encoding="unicode", xml_declaration=False)
    tmp = feed.with_name(f".{feed.name}.tmp")
    tmp.write_text('<?xml version="1.0" encoding="utf-8"?>\n' + data + "\n", encoding="utf-8")
    tmp.replace(feed)


def add(args):
    feed = Path(args.feed)
    root, channel = read(feed, args.title, args.feed_link or "")
    if not re.fullmatch(r"[0-9]{1,18}", args.build):
        raise SystemExit(f"appcast: the build must be a number: {args.build}")
    if not re.fullmatch(r"[A-Za-z0-9+/]{86}==", args.signature):
        raise SystemExit("appcast: that is not an EdDSA signature (88 characters of base64)")
    if not args.url.startswith("https://"):
        raise SystemExit(f"appcast: Sparkle downloads updates over https only: {args.url}")
    item = ET.Element("item")
    ET.SubElement(item, "title").text = f"{args.title} {args.version}"
    ET.SubElement(item, "pubDate").text = args.date or email.utils.formatdate(time.time(), usegmt=True)
    ET.SubElement(item, sp("version")).text = args.build
    ET.SubElement(item, sp("shortVersionString")).text = args.version
    if args.min_system:
        if not re.fullmatch(r"[0-9]+(\.[0-9]+){0,2}", args.min_system):
            raise SystemExit(f"appcast: not a macOS version: {args.min_system}")
        ET.SubElement(item, sp("minimumSystemVersion")).text = args.min_system
    if args.full_notes_link:
        ET.SubElement(item, sp("fullReleaseNotesLink")).text = args.full_notes_link
    notes = ""
    if args.notes_markdown:
        notes = markdown(Path(args.notes_markdown).read_text(encoding="utf-8"))
    elif args.notes_html:
        notes = Path(args.notes_html).read_text(encoding="utf-8")
    if notes.strip():
        ET.SubElement(item, "description").text = notes.strip()
    if args.commit:
        ET.SubElement(item, dk("commit")).text = args.commit
    ET.SubElement(item, "enclosure", {
        "url": args.url,
        "length": str(args.length),
        "type": "application/octet-stream",
        sp("edSignature"): args.signature,
    })

    items = [i for i in channel.findall("item") if build_of(i) != int(args.build)]
    items.append(item)
    items.sort(key=build_of, reverse=True)
    kept = items[: args.keep]
    for old in channel.findall("item"):
        channel.remove(old)
    for i in kept:
        channel.append(i)
    write(root, feed)


def newest(args):
    feed = Path(args.feed)
    if not feed.exists() or feed.stat().st_size == 0:
        return
    channel = ET.parse(feed).getroot().find("channel")
    items = channel.findall("item") if channel is not None else []
    if items:
        top_item = max(items, key=build_of)
        print(build_of(top_item), top_item.findtext(dk("commit")) or "-")


def top(args):
    """The first item of FEED (the newest: `add` keeps them so), as JSON."""
    feed = Path(args.feed)
    if not feed.exists() or feed.stat().st_size == 0:
        raise SystemExit(f"appcast: no feed at {feed}")
    root = ET.parse(feed).getroot()
    channel = root.find("channel")
    items = channel.findall("item") if root.tag == "rss" and channel is not None else []
    if not items:
        raise SystemExit(f"appcast: {feed} has no item")
    first = items[0]
    enclosure = first.find("enclosure")
    print(json.dumps({
        "version": first.findtext(sp("shortVersionString")),
        "build": first.findtext(sp("version")),
        "minimumSystemVersion": first.findtext(sp("minimumSystemVersion")),
        "url": enclosure.get("url") if enclosure is not None else None,
        "length": enclosure.get("length") if enclosure is not None else None,
        "signature": enclosure.get(sp("edSignature")) if enclosure is not None else None,
        "items": len(items),
        "newestFirst": all(build_of(items[i]) > build_of(items[i + 1]) for i in range(len(items) - 1)),
    }))


INLINE = [
    (re.compile(r"`([^`]+)`"), lambda m: f"<code>{m.group(1)}</code>"),
    (re.compile(r"\*\*([^*]+)\*\*"), lambda m: f"<strong>{m.group(1)}</strong>"),
    (re.compile(r"(?<![\w*])\*([^*]+)\*(?![\w*])"), lambda m: f"<em>{m.group(1)}</em>"),
    (re.compile(r"(?<!\w)_([^_]+)_(?!\w)"), lambda m: f"<em>{m.group(1)}</em>"),
]
LINK = re.compile(r"\[([^\]]+)\]\(((?:https://|http://|mailto:)[^)\s]+)\)")


def inline(text):
    """One line of Markdown as HTML: escaped first, so nothing of the notes becomes markup by accident."""
    out, last = [], 0
    for m in LINK.finditer(text):
        out.append(spans(html.escape(text[last : m.start()], quote=False)))
        out.append(f'<a href="{html.escape(m.group(2))}">{spans(html.escape(m.group(1), quote=False))}</a>')
        last = m.end()
    out.append(spans(html.escape(text[last:], quote=False)))
    return "".join(out)


def spans(escaped):
    for pattern, sub in INLINE:
        escaped = pattern.sub(sub, escaped)
    return escaped


def markdown(text):
    """Headings, lists, paragraphs and inline code, emphasis and links: what release notes use, nothing more."""
    out, para, lst = [], [], None

    def flush():
        nonlocal para, lst
        if para:
            out.append(f"<p>{inline(' '.join(para))}</p>")
            para = []
        if lst:
            tag, rows = lst
            out.append(f"<{tag}>" + "".join(f"<li>{inline(r)}</li>" for r in rows) + f"</{tag}>")
            lst = None

    for raw in text.splitlines():
        line = raw.rstrip()
        if not line.strip():
            flush()
            continue
        if m := re.match(r"^(#{1,4})\s+(.*)$", line):
            flush()
            level = min(len(m.group(1)) + 1, 5)  # the item's title is the page's heading
            out.append(f"<h{level}>{inline(m.group(2))}</h{level}>")
            continue
        if m := re.match(r"^\s*[-*]\s+(.*)$", line):
            if para or (lst and lst[0] != "ul"):
                flush()
            lst = lst or ("ul", [])
            lst[1].append(m.group(1))
            continue
        if m := re.match(r"^\s*\d+[.)]\s+(.*)$", line):
            if para or (lst and lst[0] != "ol"):
                flush()
            lst = lst or ("ol", [])
            lst[1].append(m.group(1))
            continue
        if lst and raw.startswith(("  ", "\t")):
            lst[1][-1] += " " + line.strip()
            continue
        if lst:
            flush()
        para.append(line.strip())
    flush()
    return "\n".join(out)


# Homebrew's names of the macOS releases (MacOSVersion::SYMBOLS), by major version.
BREW_MACOS = {"26": "tahoe", "15": "sequoia", "14": "sonoma", "13": "ventura", "12": "monterey", "11": "big_sur"}


def brew_macos(version):
    """`:tahoe` for LSMinimumSystemVersion 26.0, for the cask's `depends_on macos: :tahoe` (that macOS or later; Homebrew
    deprecated the older string form `">= :tahoe"`). Homebrew names major releases only."""
    major = version.split(".")[0]
    if major not in BREW_MACOS:
        raise SystemExit(f"appcast: no Homebrew name for macOS {version}; add it to BREW_MACOS")
    return f":{BREW_MACOS[major]}"


def main(argv):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="command", required=True)
    a = sub.add_parser("add")
    a.add_argument("feed")
    a.add_argument("--version", required=True)
    a.add_argument("--build", required=True)
    a.add_argument("--url", required=True, help="the update (the release's DMG), an https URL")
    a.add_argument("--length", required=True, type=int)
    a.add_argument("--signature", required=True)
    a.add_argument("--notes-markdown")
    a.add_argument("--notes-html")
    a.add_argument("--full-notes-link")
    a.add_argument("--commit")
    a.add_argument("--keep", type=int, default=10)
    a.add_argument("--min-system", help="the app's LSMinimumSystemVersion")
    a.add_argument("--title", default="Dikiz")
    a.add_argument("--feed-link")
    a.add_argument("--date", help="RFC 822; default now")
    n = sub.add_parser("newest")
    n.add_argument("feed")
    t = sub.add_parser("top")
    t.add_argument("feed")
    m = sub.add_parser("markdown")
    m.add_argument("file")
    b = sub.add_parser("brew-macos")
    b.add_argument("version")
    args = p.parse_args(argv)
    if args.command == "add":
        if args.keep < 1:
            raise SystemExit("appcast: --keep must be at least 1")
        add(args)
    elif args.command == "newest":
        newest(args)
    elif args.command == "top":
        top(args)
    elif args.command == "markdown":
        print(markdown(Path(args.file).read_text(encoding="utf-8")))
    elif args.command == "brew-macos":
        print(brew_macos(args.version))


if __name__ == "__main__":
    import sys

    main(sys.argv[1:])
