#!/bin/zsh
# Preview checks.
#
#   scripts/e2e-preview.sh render <file> <out.png> [dikiz-render options]
#       Headless, no registration: calls the same DikizKit factory the appex calls and
#       renders the view offscreen (WKWebView via takeSnapshot). Tests and checks by hand use this.
#
#   scripts/e2e-preview.sh ql <file> [seconds=6]
#       Real Quick Look against the REGISTERED build: opens `qlmanage -p <file>` (a window
#       appears briefly), reads the unified log for our DIKIZ-HANDLED / DIKIZ-RESULT
#       lines in that window, then terminates that qlmanage process. Run by hand only.
#   scripts/e2e-preview.sh corpus [--wait 3] [--timeout 12] [--settle 0] <file>...
#       Real Quick Look against the REGISTERED build without a window: an off-screen
#       QLPreviewView per file. Prints a TSV: file, uti, responder (our appex or "system"),
#       result, ms, handler_ms, ignored. A marker counts only if its uti/ext is the file's (first
#       match wins); markers of other types are counted in "ignored". A background request for
#       another file of the same type can still be counted: close Finder windows showing that
#       type while measuring. Integration only.
#       Do not pass secret files.
set -euo pipefail
ROOT=${0:A:h:h}
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
MODE=${1:?usage: e2e-preview.sh render|ql|corpus ...}; shift
case $MODE in
  render)
    ( cd "$ROOT/Packages/DikizKit" && swift build --product dikiz-render -q >/dev/null )
    BIN=$(cd "$ROOT/Packages/DikizKit" && swift build --product dikiz-render --show-bin-path)/dikiz-render
    "$BIN" preview "$@"
    ;;
  ql)
    FILE=${1:?file}; SECS=${2:-6}
    START=$(date '+%Y-%m-%d %H:%M:%S')
    qlmanage -p "$FILE" >/dev/null 2>&1 &
    QPID=$!
    sleep "$SECS"
    kill "$QPID" 2>/dev/null || true
    wait "$QPID" 2>/dev/null || true
    /usr/bin/log show --style compact --start "$START" \
      --predicate 'subsystem == "works.halil.dikiz" AND (eventMessage CONTAINS "DIKIZ-")' 2>/dev/null \
      | grep "DIKIZ-" | sed -E 's/^.*(DIKIZ-[A-Z0-9]+)/\1/' || echo "no DIKIZ marker: not handled by our extensions"
    ;;
  corpus)
    ( cd "$ROOT/Packages/DikizKit" && swift build --product qlpreviews -q >/dev/null )
    BIN=$(cd "$ROOT/Packages/DikizKit" && swift build --product qlpreviews --show-bin-path)/qlpreviews
    "$BIN" "$@"
    ;;
  *) echo "unknown mode $MODE"; exit 2 ;;
esac
