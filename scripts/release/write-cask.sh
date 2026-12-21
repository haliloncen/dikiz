#!/bin/bash
# The Homebrew cask of a release (docs/ci.md, "Homebrew tap"): fills packaging/homebrew/dikiz.rb from the built app and
# the DMG, and writes the result into a checkout of the tap. release.sh fills it; release.yml's publish job writes it
# into haliloncen/homebrew-tap (checked out with the tap's deploy key) and pushes.
# Adapted from Zembil (the cask steps of preview/scripts/release.sh and release.yml).
#
# Usage:
#   scripts/release/write-cask.sh fill --app Dikiz.app --dmg Dikiz-V.dmg --version V --repo OWNER/NAME --out FILE
#       (macOS) the bundle id, LSMinimumSystemVersion and App Group come from the app and its signature, the sha256 from
#       the DMG; fails if a placeholder is left
#   scripts/release/write-cask.sh tap --cask FILE --tap DIR [--commit MESSAGE]
#       (any OS) copies FILE to DIR/Casks/dikiz.rb; prints "unchanged" when the tap already has exactly that cask,
#       otherwise "updated" and, with --commit, commits it there as github-actions[bot] (GitHub's public bot identity).
#       Never pushes: the caller does (release.yml) after looking at the result.
set -euo pipefail

case ${1:-} in
  -h|--help|"") sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; [[ -n ${1:-} ]] && exit 0; exit 2 ;;
esac
command=$1
shift
root=$(cd "$(dirname "$0")/../.." && pwd)

if [[ $command == fill ]]; then
  app="" dmg="" version="" repo="" out=""
  while (( $# )); do
    case $1 in
      --app) app=${2:?}; shift 2 ;;
      --dmg) dmg=${2:?}; shift 2 ;;
      --version) version=${2:?}; shift 2 ;;
      --repo) repo=${2:?}; shift 2 ;;
      --out) out=${2:?}; shift 2 ;;
      *) echo "write-cask: unknown option $1" >&2; exit 2 ;;
    esac
  done
  [[ -d $app && -f $dmg && -n $version && $repo =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ && -n $out ]] ||
    { echo "Usage: write-cask.sh fill --app Dikiz.app --dmg Dikiz-V.dmg --version V --repo OWNER/NAME --out FILE" >&2; exit 2; }
  info() { /usr/libexec/PlistBuddy -c "Print :$1" "$app/Contents/Info.plist" 2>/dev/null || true; }
  bundleID=$(info CFBundleIdentifier)
  minSystem=$(info LSMinimumSystemVersion)
  group=$(codesign --display --entitlements - --xml "$app" 2>/dev/null | plutil -convert json -o - - 2>/dev/null |
    python3 -I -c 'import json, sys; g = json.load(sys.stdin).get("com.apple.security.application-groups", []); print(g[0] if len(g) == 1 else "")' || true)
  [[ -n $bundleID ]] || { echo "write-cask: the app has no CFBundleIdentifier" >&2; exit 1; }
  [[ -n $group ]] || { echo "write-cask: the app's signature does not carry exactly one App Group" >&2; exit 1; }
  brewMacOS=$(python3 -I "$root/scripts/release/appcast.py" brew-macos "$minSystem")
  sha=$(shasum -a 256 "$dmg" | awk '{ print $1 }')
  mkdir -p "$(dirname "$out")"
  # The template's own notes ("# (template) …") stay out of the cask.
  sed -e '/^# (template)/d' -e "s|@VERSION@|$version|g" -e "s|@SHA256@|$sha|g" -e "s|@REPO@|$repo|g" \
    -e "s|@BUNDLE_ID@|$bundleID|g" -e "s|@APP_GROUP@|$group|g" -e "s|@MACOS@|$brewMacOS|g" \
    "$root/packaging/homebrew/dikiz.rb" > "$out"
  if grep -q '@[A-Z0-9_]*@' "$out"; then echo "write-cask: a placeholder is left in $out" >&2; exit 1; fi
  echo "   $out (dikiz $version, $bundleID, $group, macOS $brewMacOS)"
  exit 0
fi

if [[ $command == tap ]]; then
  cask="" tap="" message=""
  while (( $# )); do
    case $1 in
      --cask) cask=${2:?}; shift 2 ;;
      --tap) tap=${2:?}; shift 2 ;;
      --commit) message=${2:?}; shift 2 ;;
      *) echo "write-cask: unknown option $1" >&2; exit 2 ;;
    esac
  done
  [[ -f $cask && -d $tap ]] || { echo "Usage: write-cask.sh tap --cask FILE --tap DIR [--commit MESSAGE]" >&2; exit 2; }
  if grep -q '@[A-Z0-9_]*@' "$cask"; then echo "write-cask: $cask still has a placeholder" >&2; exit 1; fi
  mkdir -p "$tap/Casks"
  cp "$cask" "$tap/Casks/dikiz.rb"
  if git -C "$tap" ls-files --error-unmatch Casks/dikiz.rb > /dev/null 2>&1 && git -C "$tap" diff --quiet -- Casks/dikiz.rb; then
    echo "unchanged"
    exit 0
  fi
  echo "updated"
  if [[ -n $message ]]; then
    git -C "$tap" add Casks/dikiz.rb
    git -C "$tap" -c user.name="github-actions[bot]" -c user.email="41898282+github-actions[bot]@users.noreply.github.com" \
      commit --quiet -m "$message"
    git -C "$tap" log -1 --format='   %h %s'
  fi
  exit 0
fi

echo "write-cask: unknown command $command (fill or tap)" >&2
exit 2
