#!/bin/zsh
# End-to-end thumbnails through QLThumbnailGenerator (the path Finder uses), against
# whatever build is REGISTERED (one registered copy at a time).
#   scripts/e2e-thumbs.sh <out-dir> <file>... [-- qlthumbs options: --size 256 --icon --no-copy]
# Files are copied to <out-dir>/work/<n>/<original name> (fresh paths, no cache hits; the name is
# kept because many types come from it); the originals are only read. Prints a TSV: file, uti,
# result, ms, responder (our appex from a DIKIZ-HANDLED marker whose uti/ext is this file's,
# "-" = system/other extension or cache), png, ignored (markers of other types in the window; a
# background request for another file of the same type can still be counted, so close Finder
# windows showing that type while measuring).
# Do not pass secret files.
set -euo pipefail
ROOT=${0:A:h:h}
OUT=${1:?usage: e2e-thumbs.sh <out-dir> <file>...}; shift
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
( cd "$ROOT/Packages/DikizKit" && swift build --product qlthumbs -q >/dev/null )
BIN=$(cd "$ROOT/Packages/DikizKit" && swift build --product qlthumbs --show-bin-path)/qlthumbs
mkdir -p "$OUT"
"$BIN" --out "$OUT" "$@" | tee "$OUT/report.tsv"
