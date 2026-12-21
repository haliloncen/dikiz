#!/bin/bash
# Makes the release DMG from a signed (and, in a real release, stapled) Dikiz.app: the app, a link to /Applications and
# the background art (packaging/dmg), compressed (ULFO), then signed. release.sh notarizes and staples it afterwards.
# Adapted from Zembil (the DMG step of preview/scripts/release.sh).
#
# Usage: scripts/release/make-dmg.sh <Dikiz.app> <out.dmg> [--identity ID] [--timestamp] [--layout finder|plain]
#   --identity ID      sign the DMG with this identity: a certificate's SHA-1 (what release.sh passes) or "-" (ad hoc,
#                      the default)
#   --timestamp        a secure timestamp on the DMG's signature (needs the network; a real release)
#   --layout finder    mount the image read-write and let Finder lay the window out (background, icon places), at most
#                      two minutes, plainly otherwise. Opens a Finder window: only on a CI runner (release.yml), never on
#                      a Mac someone is using.
#   --layout plain     (default; DMG_LAYOUT sets the default too) no mounting: the image holds the app, the link and the
#                      art, and Finder shows it as a plain window.
# The volume is named after the app ("Dikiz"). An existing out.dmg is replaced.
set -euo pipefail

case ${1:-} in
  -h|--help) sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
esac
app=${1:-} dmg=${2:-}
[[ -n $app && -d $app && -n $dmg ]] || { echo "Usage: make-dmg.sh <Dikiz.app> <out.dmg> [--identity ID] [--timestamp] [--layout finder|plain]" >&2; exit 2; }
shift 2
app=${app%/}
identity=- timestamp=(--timestamp=none) layout=${DMG_LAYOUT:-plain}
while (( $# )); do
  case $1 in
    --identity) identity=${2:?--identity needs a value}; shift 2 ;;
    --timestamp) timestamp=(--timestamp); shift ;;
    --layout) layout=${2:?--layout needs finder or plain}; shift 2 ;;
    *) echo "make-dmg: unknown option $1" >&2; exit 2 ;;
  esac
done
case $layout in finder|plain) ;; *) echo "make-dmg: --layout is finder or plain, not $layout" >&2; exit 2 ;; esac
root=$(cd "$(dirname "$0")/../.." && pwd)
appFile=${app##*/}
volume=${appFile%.app}

tmp=$(mktemp -d "${TMPDIR:-/tmp}/dikiz-dmg.XXXXXX")
device=""
cleanup() {
  if [[ -n $device ]]; then hdiutil detach -quiet "$device" 2>/dev/null || hdiutil detach -quiet -force "$device" 2>/dev/null || true; fi
  rm -rf "${tmp:?}"
}
trap cleanup EXIT

echo "==> DMG ${dmg##*/} ($layout layout)"
stage="$tmp/stage"
mkdir -p "$stage/.background"
ditto "$app" "$stage/$appFile"
ln -s /Applications "$stage/Applications"
art=0
if swift "$root/packaging/dmg/background.swift" "$stage/.background/background.tiff" > /dev/null 2>"$tmp/art.log"; then
  art=1
else
  sed 's/^/   background.swift: /' "$tmp/art.log" >&2
  rm -rf "$stage/.background"
  echo "   no background art (plain window)"
fi

# hdiutil fails now and then on a busy runner ("Resource busy"); three tries.
hdiutil_create() {
  local try
  for try in 1 2 3; do
    if hdiutil create -quiet "$@"; then return 0; fi
    echo "   hdiutil create failed (try $try of 3)" >&2
    sleep $(( try * 5 ))
  done
  return 1
}

rm -f "$dmg"
mkdir -p "$(dirname "$dmg")"
if [[ $layout == plain ]]; then
  hdiutil_create -volname "$volume" -srcfolder "$stage" -fs HFS+ -format ULFO "$dmg"
else
  hdiutil_create -volname "$volume" -srcfolder "$stage" -fs HFS+ -format UDRW "$tmp/rw.dmg"
  device=$(hdiutil attach -readwrite -noverify -noautoopen "$tmp/rw.dmg" | awk '/\/Volumes\// { print $1; exit }')
  if (( art )); then
    # Finder may wait for an Automation permission nobody can give on a runner: at most two minutes, then plain.
    perl -e 'alarm shift; exec @ARGV' 120 osascript "$root/packaging/dmg/layout.applescript" "$volume" "$appFile" ||
      echo "   Finder did not lay out the window; the DMG stays plain"
  fi
  sync
  hdiutil detach -quiet "$device" || hdiutil detach -quiet -force "$device"
  device=""
  hdiutil convert -quiet "$tmp/rw.dmg" -format ULFO -o "$dmg"
fi
codesign --force "${timestamp[@]}" --sign "$identity" "$dmg"
codesign --verify "$dmg"
echo "   $dmg ($(du -h "$dmg" | awk '{ print $1 }'), signed $( [[ $identity == - ]] && echo "ad hoc" || echo "by $identity"))"
