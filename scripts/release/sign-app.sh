#!/bin/bash
# Signs Dikiz.app inside out, every piece with the hardened runtime, then checks every piece (docs/ci.md, "Signing").
# Adapted from Zembil (preview/scripts/sign-app.sh), rewritten for bash 3.2 and for an app with extensions.
#
# Order (what a piece contains is signed before the piece):
#   1. each extension's own nested code (Contents/Frameworks, if any), then the extension (Contents/PlugIns/*.appex and
#      Contents/Extensions/*.appex) with its entitlements file Extensions/<Name>/<Name>.entitlements;
#   2. Sparkle, when the app carries it: Versions/B/XPCServices/Installer.xpc, Downloader.xpc (its own entitlements kept,
#      as Sparkle's documentation asks), Versions/B/Autoupdate, Versions/B/Updater.app, then Sparkle.framework. The XPC
#      services are only for sandboxed apps: when App/<App>.entitlements does not turn on com.apple.security.app-sandbox
#      (Dikiz's app does not; its extensions do), they are removed from the framework before anything is signed;
#   3. every other framework or dylib in Contents/Frameworks;
#   4. the app with App/<App>.entitlements (App/Dikiz.entitlements).
# Never `codesign --deep` to sign; --deep is only used to verify. Afterwards every piece must carry the identity asked
# for (the leaf certificate's SHA-1, "Signature=adhoc" for "-", or a certificate name that begins with the identity),
# the runtime flag and exactly its entitlements (the repository's file, normalised by plutil; Sparkle's pieces and
# other frameworks none, Downloader.xpc whatever Sparkle gave it), and `codesign --verify --strict --deep` must pass.
#
# Usage: scripts/release/sign-app.sh <Dikiz.app> <identity> [--timestamp]
#   identity     a certificate's SHA-1 (40 hex digits; what release.sh passes: codesign reads a name with a non-ASCII
#                letter wrongly without a UTF-8 CoreFoundation text encoding), a codesign identity name, or "-" (ad hoc)
#   --timestamp  a secure timestamp from Apple (needs the network; notarization requires it)
set -euo pipefail

case ${1:-} in
  -h|--help) sed -n '2,23p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
esac
app=${1:-} identity=${2:-}
[[ -n $app && -d $app && -n $identity ]] || { echo "Usage: sign-app.sh <Dikiz.app> <identity> [--timestamp]" >&2; exit 2; }
app=${app%/}
timestamp=(--timestamp=none)
case ${3:-} in
  --timestamp) timestamp=(--timestamp) ;;
  "") ;;
  *) echo "sign-app: unknown option $3" >&2; exit 2 ;;
esac
root=$(cd "$(dirname "$0")/../.." && pwd)
appName=$(basename "$app" .app)

# Every piece in signing order, and the entitlements file each one gets ("" = none, "keep" = its own, kept).
pieces=() wants=()
add() { pieces+=("$1"); wants+=("$2"); }
nested_code() {  # the frameworks and dylibs directly in <bundle>/Contents/Frameworks
  local f
  for f in "$1"/Contents/Frameworks/*.framework "$1"/Contents/Frameworks/*.dylib; do
    if [[ -e $f ]]; then echo "$f"; fi
  done
}

for appex in "$app"/Contents/PlugIns/*.appex "$app"/Contents/Extensions/*.appex; do
  [[ -d $appex ]] || continue
  while IFS= read -r code; do
    if [[ -n $code ]]; then add "$code" ""; fi
  done < <(nested_code "$appex")
  name=$(basename "$appex" .appex)
  file="$root/Extensions/$name/$name.entitlements"
  [[ -f $file ]] || { echo "sign-app: no entitlements file for $name.appex (Extensions/$name/$name.entitlements)" >&2; exit 1; }
  add "$appex" "$file"
done

appEntitlements="$root/App/$appName.entitlements"
[[ -f $appEntitlements ]] || { echo "sign-app: no $appEntitlements" >&2; exit 1; }
appSandboxed=0
# PlistBuddy, not `plutil -extract`: plutil reads the dots of the key as a key path.
if [[ $(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.app-sandbox' "$appEntitlements" 2>/dev/null || true) == true ]]; then appSandboxed=1; fi

sparkle="$app/Contents/Frameworks/Sparkle.framework"
if [[ -d $sparkle ]]; then
  versions="$sparkle/Versions/B"
  [[ -d $versions ]] || versions="$sparkle/Versions/Current"
  # Sparkle's XPC services exist for sandboxed apps only. Sparkle's "Sandboxing" page
  # (https://sparkle-project.org/documentation/sandboxing/): "The Installer XPC Service is required for Sandboxed
  # applications", the Downloader "is only needed for Sandboxed applications that do not request the
  # com.apple.security.network.client entitlement", and "If you do not sandbox your application and thus do not enable
  # Sparkle's XPC Services ... you may choose to remove these services". The app is not sandboxed and its Info.plist
  # enables neither service (no SUEnableInstallerLauncherService, no SUEnableDownloaderService): Autoupdate installs,
  # and the services would be code shipped, signed and never run. Zembil's bundle.sh removes them too. The top-level
  # XPCServices link goes with them.
  if (( ! appSandboxed )) && [[ -e $versions/XPCServices || -L $sparkle/XPCServices ]]; then
    rm -rf "${versions:?}/XPCServices" "${sparkle:?}/XPCServices"
    echo "   removed Sparkle's XPC services (${appName}.app is not sandboxed)"
  fi
  if [[ -e $versions/XPCServices/Installer.xpc ]]; then add "$versions/XPCServices/Installer.xpc" ""; fi
  if [[ -e $versions/XPCServices/Downloader.xpc ]]; then add "$versions/XPCServices/Downloader.xpc" keep; fi
  for part in Autoupdate Updater.app; do
    [[ -e $versions/$part ]] || { echo "sign-app: Sparkle.framework lacks $part" >&2; exit 1; }
    add "$versions/$part" ""
  done
  add "$sparkle" ""
fi
while IFS= read -r code; do
  if [[ -n $code && $code != "$sparkle" ]]; then add "$code" ""; fi
done < <(nested_code "$app")

add "$app" "$appEntitlements"

for i in "${!pieces[@]}"; do
  want=${wants[$i]}
  if [[ -n $want && $want != keep ]]; then
    plutil -lint -s "$want" || { echo "sign-app: $want is not a valid plist" >&2; exit 1; }
    if grep -q '\$[({]' "$want"; then
      echo "sign-app: $want uses build settings (\$(…)); sign-app.sh signs with the file as it is" >&2
      exit 1
    fi
  fi
done

# Finder information and other extended attributes make codesign fail ("resource fork, Finder information, or similar
# detritus not allowed").
xattr -cr "$app"

echo "==> Sign ${app##*/} inside out (${#pieces[@]} pieces) with $( [[ $identity == - ]] && echo "ad hoc" || echo "$identity")"
for i in "${!pieces[@]}"; do
  piece=${pieces[$i]} want=${wants[$i]}
  extra=()
  case $want in
    "") ;;
    keep) extra=(--preserve-metadata=entitlements) ;;
    *) extra=(--entitlements "$want") ;;
  esac
  codesign --force --options runtime "${timestamp[@]}" ${extra[@]+"${extra[@]}"} --sign "$identity" "$piece"
done

# A piece's entitlements as a normalised plist, empty when it has none.
entitlements_of() { codesign --display --entitlements - --xml "$1" 2>/dev/null | plutil -convert xml1 -o - - 2>/dev/null || true; }
certs=$(mktemp -d "${TMPDIR:-/tmp}/sign-app.XXXXXX")
trap 'rm -rf "${certs:?}"' EXIT
# The SHA-1 of the certificate a piece is signed with (its leaf, the first one codesign extracts), in capitals.
leaf_hash() {
  rm -f "$certs"/cert*
  codesign --display --extract-certificates="$certs/cert" "$1" > /dev/null 2>&1 || true
  if [[ -s $certs/cert0 ]]; then shasum -a 1 "$certs/cert0" | awk '{ print toupper($1) }'; fi
}
upper=$(printf '%s' "$identity" | tr '[:lower:]' '[:upper:]')

for i in "${!pieces[@]}"; do
  piece=${pieces[$i]} want=${wants[$i]}
  short=${piece#"$app"/}
  if [[ $piece == "$app" ]]; then short=${app##*/}; fi
  details=$(codesign --display --verbose=2 "$piece" 2>&1)
  if [[ $identity == - ]]; then
    [[ $details == *"Signature=adhoc"* ]] || { echo "sign-app: $short is not signed ad hoc" >&2; exit 1; }
  elif [[ $identity =~ ^[0-9A-Fa-f]{40}$ ]]; then
    leaf=$(leaf_hash "$piece")
    [[ $leaf == "$upper" ]] || { echo "sign-app: $short is signed by the certificate '${leaf:-none}', not '$upper'" >&2; exit 1; }
  else
    authority=$(printf '%s\n' "$details" | sed -n 's/^Authority=//p' | head -1)
    [[ $authority == "$identity"* ]] || { echo "sign-app: $short is signed by '${authority:-nobody}', not '$identity'" >&2; exit 1; }
  fi
  flags=$(printf '%s\n' "$details" | sed -n 's/^CodeDirectory .*flags=0x[0-9a-f]*(\([^)]*\)).*/\1/p')
  [[ $flags == *runtime* ]] || { echo "sign-app: $short lacks the hardened runtime" >&2; exit 1; }
  have=$(entitlements_of "$piece")
  case $want in
    keep) ;;
    "") [[ -z $have ]] || { echo "sign-app: $short carries entitlements; it should have none" >&2; exit 1; } ;;
    *) [[ $have == "$(plutil -convert xml1 -o - "$want")" ]] ||
         { echo "sign-app: $short does not carry exactly the entitlements of ${want#"$root"/}" >&2; exit 1; } ;;
  esac
done
codesign --verify --strict --deep "$app"
echo "   ${#pieces[@]} pieces signed, each with the runtime flag and its own entitlements; codesign --verify --strict --deep ok"
