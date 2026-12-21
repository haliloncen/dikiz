#!/bin/bash
# Checks what release.sh left in its folder before anything of it is published (docs/ci.md), and writes SHA256SUMS.txt
# next to it. Every id is read from the built app, none is assumed:
#   the app       version, build number, bundle id; every extension's id under the app's; one App Group, the same in
#                 every piece; arm64 only, LSMinimumSystemVersion and minos MIN_SYSTEM; codesign --verify --strict
#                 --deep; every piece with the runtime flag, the app's certificate and exactly its entitlements file;
#                 every extension sandboxed; with Sparkle: the version sparkle-tools.sh pins, no XPC services in an
#                 app outside the sandbox, SUFeedURL and SUPublicEDKey; ThirdPartyNotices.json with Zembil's entry
#                 (Apache-2.0) and, with Sparkle, Sparkle's (a rehearsal warns, a real release fails);
#   the DMG       signed; mounted read-only and hidden: the very same app (same CDHash), the Applications link, the art;
#   the appcast   top item: version, build, the DMG's URL and length, minimumSystemVersion, an EdDSA signature that
#                 verifies against the app's SUPublicEDKey (ed25519-verify.swift);
#   the cask      version, the DMG's sha256 and URL, depends_on arch and macos, auto_updates, zap of the App Group's
#                 container and Application Scripts folder, and the zap's pluginkit line that gives Apple's 3D preview back;
#   a real release also: Developer ID with a secure timestamp, stapled tickets, Gatekeeper's yes for the app and the DMG.
# Adapted from Zembil (preview/scripts/ci/verify-release.sh).
#
# Usage: scripts/release/verify-release.sh <dist folder> --version V [options]
#   --bundle-id ID       the CFBundleIdentifier the release must carry (default BUNDLE_ID, else works.halil.dikiz)
#   --repo R             the GitHub repository the appcast and the cask point at (default haliloncen/dikiz)
#   --feed URL           the SUFeedURL a Sparkle build must carry (default FEED_URL, else https://dikiz.halil.works/appcast.xml)
#   --dry-run            a folder from `release.sh --dry-run`: ad hoc signatures, no tickets, maybe no appcast
#   --unnotarized        a folder from `release.sh --unnotarized`: Developer ID and a timestamp, but never sent to
#                        Apple, so Gatekeeper must answer exactly "Unnotarized Developer ID" (recorded, not a failure)
#   --ed-public-key KEY  rehearsals only (--dry-run, --unnotarized): the public key of the throwaway update key, used
#                        when the app carries no SUPublicEDKey yet; a real release checks against the app's own key
# MIN_SYSTEM (default 26.0) is the macOS the app and every extension must say; SPARKLE_VERSION (default: the one
# scripts/release/sparkle-tools.sh pins) the Sparkle.framework the app must carry. Works without any secret.
set -euo pipefail

case ${1:-} in
  -h|--help) sed -n '2,29p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
esac
dist="" version="" bundleID=${BUNDLE_ID:-works.halil.dikiz} repo=haliloncen/dikiz
feedURL=${FEED_URL:-https://dikiz.halil.works/appcast.xml} mode=real edPublicKey=""
while (( $# )); do
  case $1 in
    --version) version=${2:?}; shift 2 ;;
    --bundle-id) bundleID=${2:?}; shift 2 ;;
    --repo) repo=${2:?}; shift 2 ;;
    --feed) feedURL=${2:?}; shift 2 ;;
    --dry-run) mode=dry-run; shift ;;
    --unnotarized) mode=unnotarized; shift ;;
    --ed-public-key) edPublicKey=${2:?}; shift 2 ;;
    -*) echo "verify-release: unknown option $1" >&2; exit 2 ;;
    *) [[ -z $dist ]] || { echo "verify-release: one folder" >&2; exit 2; }; dist=${1%/}; shift ;;
  esac
done
[[ -d $dist && -n $version ]] || { echo "Usage: $(basename "$0") <dist folder> --version V [--bundle-id ID] [--repo R] [--dry-run|--unnotarized]" >&2; exit 2; }
if [[ -n $edPublicKey && $mode == real ]]; then
  echo "verify-release: --ed-public-key is for rehearsals; a real release is checked against the app's SUPublicEDKey" >&2
  exit 2
fi
minSystem=${MIN_SYSTEM:-26.0}

failures=0
fail() { echo "   FAIL $*" >&2; if [[ -n ${GITHUB_ACTIONS:-} ]]; then echo "::error title=verify-release::$*"; fi; failures=$((failures + 1)); }
warn() { echo "   warn $*"; if [[ -n ${GITHUB_ACTIONS:-} ]]; then echo "::warning title=verify-release::$*"; fi; return 0; }
ok() { echo "   ok   $*"; }
# A problem a real release must not have; a rehearsal (--dry-run, --unnotarized) only warns.
serious() { if [[ $mode == real ]]; then fail "$*"; else warn "$* (a real release fails here)"; fi; }
note() { echo "   note $*"; }
# expect <ok text> <failure text> <command …>: a check that counts, without A && B || C.
expect() {
  local good=$1 bad=$2
  shift 2
  if "$@"; then ok "$good"; else fail "$bad"; fi
}
# like <text> <glob>: the text matches the glob (unquoted on purpose: the pattern is a glob).
# shellcheck disable=SC2254
like() { case $1 in $2) return 0 ;; esac; return 1; }
same() { [[ -n $1 && $1 == "$2" ]]; }

scripts=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$scripts/../.." && pwd)
app="$dist/Dikiz.app" dmg="$dist/Dikiz-$version.dmg" feed="$dist/appcast.xml" cask="$dist/dikiz.rb"
dmgURL="https://github.com/$repo/releases/download/v$version/Dikiz-$version.dmg"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/verify-release.XXXXXX")
mounted=""
# `codesign --verify --deep` registers a Developer ID-signed app with LaunchServices: on the way out, exactly this
# folder's copy is taken out again, so that a release folder never competes with the installed Dikiz.
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
cleanup() {
  if [[ -n $mounted ]]; then hdiutil detach -quiet "$mounted" 2>/dev/null || hdiutil detach -quiet -force "$mounted" 2>/dev/null || true; fi
  if [[ -x $lsregister && -d $app ]]; then "$lsregister" -u "$app" > /dev/null 2>&1 || true; fi
  rm -rf "${tmp:?}"
}
trap cleanup EXIT

echo "==> Verify $dist (Dikiz $version, $mode)"
for f in "$app" "$dmg" "$cask"; do [[ -e $f ]] || fail "missing ${f##*/}"; done
(( failures == 0 )) || exit 1

info() { /usr/libexec/PlistBuddy -c "Print :$2" "$1/Contents/Info.plist" 2>/dev/null || true; }
build=$(info "$app" CFBundleVersion)
actualID=$(info "$app" CFBundleIdentifier)
expect "version $version (build $build)" "the app's version is $(info "$app" CFBundleShortVersionString), not $version" \
  test "$(info "$app" CFBundleShortVersionString)" = "$version"
if [[ $build =~ ^[0-9]{1,18}$ ]]; then ok "build number $build"; else fail "CFBundleVersion is not a build number: ${build:-missing}"; fi
expect "bundle id $actualID" "bundle id is ${actualID:-missing}, not $bundleID" test "$actualID" = "$bundleID"

# The pieces: every extension, Sparkle's parts, other frameworks, and the app last.
extensions=()
for appex in "$app"/Contents/PlugIns/*.appex "$app"/Contents/Extensions/*.appex; do
  if [[ -d $appex ]]; then extensions+=("$appex"); fi
done
expect "${#extensions[@]} extensions" "the app carries no extension" test "${#extensions[@]}" -gt 0
for appex in ${extensions[@]+"${extensions[@]}"}; do
  id=$(info "$appex" CFBundleIdentifier)
  if [[ $id != "$actualID".* ]]; then fail "${appex##*/}'s id $id is not under $actualID"; fi
done
ok "every extension's id is under $actualID"

# Platform: Apple silicon only, macOS $minSystem and later.
platformOK=1
for bundle in "$app" ${extensions[@]+"${extensions[@]}"}; do
  bin="$bundle/Contents/MacOS/$(info "$bundle" CFBundleExecutable)"
  archs=$(lipo -archs "$bin" 2>/dev/null || echo "?")
  minsys=$(info "$bundle" LSMinimumSystemVersion)
  minos=$(vtool -show-build "$bin" 2>/dev/null | awk '$1 == "minos" { print $2 }' | sort -u | paste -sd, -)
  if [[ $archs != arm64 || $minsys != "$minSystem" || $minos != "$minSystem" ]]; then
    fail "${bundle##*/}: archs=$archs LSMinimumSystemVersion=${minsys:-?} minos=${minos:-?} (want arm64, $minSystem, $minSystem)"
    platformOK=0
  fi
done
if (( platformOK )); then ok "arm64 only, LSMinimumSystemVersion $minSystem, minos $minSystem (app and ${#extensions[@]} extensions)"; fi

expect "codesign --verify --strict --deep" "codesign --verify --strict --deep fails for the app" \
  codesign --verify --strict --deep "$app"

entitlements_of() { codesign --display --entitlements - --xml "$1" 2>/dev/null | plutil -convert xml1 -o - - 2>/dev/null || true; }
entitlement_json() { codesign --display --entitlements - --xml "$1" 2>/dev/null | plutil -convert json -o - - 2>/dev/null || echo '{}'; }
groups_of() {  # the App Groups of a piece, one line, sorted
  entitlement_json "$1" | python3 -I -c 'import json, sys; print(" ".join(sorted(json.load(sys.stdin).get("com.apple.security.application-groups", []))))'
}
leaf_hash() {
  rm -f "$tmp"/cert*
  codesign --display --extract-certificates="$tmp/cert" "$1" > /dev/null 2>&1 || true
  if [[ -s $tmp/cert0 ]]; then shasum -a 1 "$tmp/cert0" | awk '{ print toupper($1) }'; fi
}
appDetails=$(codesign --display --verbose=2 "$app" 2>&1)
appLeaf=$(leaf_hash "$app")
team=$(printf '%s\n' "$appDetails" | sed -n 's/^TeamIdentifier=//p' | head -1)
appGroups=$(groups_of "$app")

sparkle="$app/Contents/Frameworks/Sparkle.framework"
others=()
if [[ -d $sparkle ]]; then
  for part in Versions/B/XPCServices/Installer.xpc Versions/B/XPCServices/Downloader.xpc Versions/B/Autoupdate Versions/B/Updater.app; do
    if [[ -e $sparkle/$part ]]; then others+=("$sparkle/$part"); fi
  done
fi
for code in "$app"/Contents/Frameworks/*.framework "$app"/Contents/Frameworks/*.dylib; do
  if [[ -e $code ]]; then others+=("$code"); fi
done

pieceProblems=0
check_piece() {  # check_piece <piece> <entitlements file, "" for none, "any" to skip>
  local piece=$1 want=$2 short details leaf have
  short=${piece#"$app"/}
  details=$(codesign --display --verbose=2 "$piece" 2>&1)
  if ! like "$details" '*flags=*runtime*'; then fail "$short lacks the hardened runtime"; pieceProblems=1; fi
  if [[ $mode == dry-run ]]; then
    if ! like "$details" '*Signature=adhoc*'; then warn "$short: a dry run is expected to be signed ad hoc"; fi
  else
    leaf=$(leaf_hash "$piece")
    if [[ -z $leaf || $leaf != "$appLeaf" ]]; then fail "$short is signed by the certificate '${leaf:-none}', not the app's '$appLeaf'"; pieceProblems=1; fi
    if ! like "$details" '*Timestamp=*'; then fail "$short has no secure timestamp"; pieceProblems=1; fi
  fi
  case $want in
    any) ;;
    "") have=$(entitlements_of "$piece"); if [[ -n $have ]]; then fail "$short carries entitlements; it should have none"; pieceProblems=1; fi ;;
    *) if ! same "$(plutil -convert xml1 -o - "$want" 2>/dev/null || true)" "$(entitlements_of "$piece")"; then
         fail "$short's entitlements are not those of ${want#"$root"/}"; pieceProblems=1
       fi ;;
  esac
}
check_piece "$app" "$root/App/Dikiz.entitlements"
for appex in ${extensions[@]+"${extensions[@]}"}; do
  name=$(basename "$appex" .appex)
  check_piece "$appex" "$root/Extensions/$name/$name.entitlements"
  sandbox=$(entitlement_json "$appex" | python3 -I -c 'import json, sys; print(json.load(sys.stdin).get("com.apple.security.app-sandbox", False))')
  if [[ $sandbox != True ]]; then fail "${appex##*/} is not sandboxed"; pieceProblems=1; fi
  if [[ $(groups_of "$appex") != "$appGroups" ]]; then fail "${appex##*/}'s App Groups ($(groups_of "$appex")) are not the app's ($appGroups)"; pieceProblems=1; fi
done
for piece in ${others[@]+"${others[@]}"}; do
  if [[ $piece == */Downloader.xpc ]]; then check_piece "$piece" any; else check_piece "$piece" ""; fi
done
if (( pieceProblems == 0 )); then
  ok "$(( ${#extensions[@]} + ${#others[@]} + 1 )) pieces: runtime flag, one certificate, entitlements as in the repository, extensions sandboxed"
fi

# One App Group, "<team>.<bundle id>" (the TEAMID prefix needs no provisioning profile), the same in every piece.
if [[ -z $appGroups || $appGroups == *" "* ]]; then
  fail "the app has ${appGroups:-no} App Group(s); Dikiz shares its settings through exactly one"
elif [[ $appGroups != *".$actualID" ]]; then
  fail "the App Group $appGroups is not <team>.$actualID"
elif [[ $mode != dry-run && -n $team && $appGroups != "$team.$actualID" ]]; then
  fail "the App Group $appGroups does not carry the signing team $team"
else
  ok "App Group $appGroups in every piece"
fi

if [[ -d $sparkle ]]; then
  # The tools that sign the update and the framework that checks it are one Sparkle release: the version is pinned in
  # sparkle-tools.sh, and project.yml must pin the same one (exactVersion), or a package update would slip in unseen.
  # shellcheck disable=SC2016  # the sed program matches the text "${SPARKLE_VERSION:-…}" in sparkle-tools.sh
  sparkleWant=${SPARKLE_VERSION:-$(sed -n 's/^SPARKLE_VERSION=\${SPARKLE_VERSION:-\([^}]*\)}$/\1/p' "$scripts/sparkle-tools.sh")}
  sparkleVersion=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$sparkle/Versions/B/Resources/Info.plist" 2>/dev/null || echo "?")
  expect "Sparkle $sparkleVersion embedded (the version sparkle-tools.sh pins)" \
    "Sparkle.framework is ${sparkleVersion}, not ${sparkleWant:-?} (sparkle-tools.sh; project.yml must say exactVersion: ${sparkleWant:-?})" \
    same "$sparkleVersion" "$sparkleWant"
  # Sparkle's XPC services are for sandboxed apps only; sign-app.sh removes them from an app outside the sandbox.
  appSandbox=$(entitlement_json "$app" | python3 -I -c 'import json, sys; print(json.load(sys.stdin).get("com.apple.security.app-sandbox", False))')
  if [[ $appSandbox != True ]]; then
    if [[ -e $sparkle/Versions/B/XPCServices || -e $sparkle/XPCServices || -L $sparkle/XPCServices ]]; then
      fail "Sparkle.framework carries XPCServices, which only a sandboxed app needs; the app is not sandboxed (sign-app.sh removes them)"
    else
      ok "no Sparkle XPC services (the app is not sandboxed)"
    fi
  fi
  expect "feed $feedURL" "SUFeedURL is '$(info "$app" SUFeedURL)', not $feedURL" test "$(info "$app" SUFeedURL)" = "$feedURL"
  publicKey=$(info "$app" SUPublicEDKey)
  keyBytes=$(printf '%s' "$publicKey" | base64 --decode 2>/dev/null | wc -c | tr -d ' ' || true)
  expect "SUPublicEDKey present (32 bytes)" "SUPublicEDKey is missing or not an ed25519 key: '${publicKey}'" test "${keyBytes:-0}" = 32
else
  publicKey=""
  if [[ $mode == real ]]; then
    fail "no Sparkle.framework in the app: a release must be able to update itself"
  else
    warn "no Sparkle.framework in the app yet: no SUFeedURL or SUPublicEDKey to check (a real release fails here)"
  fi
fi

# The About pane's licences (dikiz-host-tool notices): every entry "name<TAB>licence". Zembil's ported code (Apache-2.0)
# is always in the app; Sparkle (MIT) when it is embedded.
notices="$app/Contents/Resources/ThirdPartyNotices.json"
if [[ -s $notices ]]; then
  entries=$(python3 -I -c 'import json, sys
d = json.load(open(sys.argv[1]))
for e in (d.get("entries", []) if isinstance(d, dict) else d):
    print(str(e.get("name", "")).replace("\t", " ") + "\t" + str(e.get("licence", "")))' "$notices" 2>/dev/null || true)
  if [[ -z $entries ]]; then
    serious "Contents/Resources/ThirdPartyNotices.json has no entries or is not JSON"
  else
    ok "third-party notices in the app ($(printf '%s\n' "$entries" | wc -l | tr -d ' ') entries)"
    if [[ -n $(printf '%s\n' "$entries" | awk -F '\t' 'tolower($1) == "zembil" && $2 ~ /Apache-2\.0/') ]]; then
      ok "third-party notices name Zembil (Apache-2.0, the ported settings window)"
    else
      serious "ThirdPartyNotices.json has no Zembil entry under Apache-2.0 (the settings window's code is ported from it; NOTICE)"
    fi
    if [[ -d $sparkle ]]; then
      if [[ -n $(printf '%s\n' "$entries" | awk -F '\t' 'tolower($1) ~ /^sparkle/') ]]; then
        ok "third-party notices name Sparkle (embedded)"
      else
        serious "ThirdPartyNotices.json has no Sparkle entry although Sparkle.framework is embedded"
      fi
    fi
  fi
else
  serious "no Contents/Resources/ThirdPartyNotices.json in the app (the About pane's licences)"
fi

case $mode in
  dry-run)
    if like "$appDetails" '*Signature=adhoc*'; then ok "signed ad hoc (dry run)"; else warn "a dry run is expected to be signed ad hoc"; fi
    ;;
  *)
    authority=$(printf '%s\n' "$appDetails" | sed -n 's/^Authority=//p' | head -1)
    expect "$authority (certificate SHA-1 $appLeaf)" "signed by '${authority:-nobody}', not Developer ID Application" \
      like "$authority" 'Developer ID Application:*'
    expect "secure timestamp" "no secure timestamp (notarization requires one)" like "$appDetails" '*Timestamp=*'
    ;;
esac
if [[ $mode == real ]]; then
  expect "app ticket stapled" "no stapled ticket on the app" xcrun stapler validate -q "$app"
  expect "DMG ticket stapled" "no stapled ticket on the DMG" xcrun stapler validate -q "$dmg"
  expect "Gatekeeper accepts the app" "spctl rejects the app" spctl --assess --type execute "$app"
  expect "Gatekeeper accepts the DMG" "spctl rejects the DMG" spctl --assess --type open --context context:primary-signature "$dmg"
elif [[ $mode == unnotarized ]]; then
  # Never sent to Apple: Gatekeeper refuses it, and must say why in exactly these words (a broken signature would read
  # differently). Recorded, not a failure.
  verdict=$(spctl --assess --type execute -vv "$app" 2>&1 || true)
  source=$(printf '%s\n' "$verdict" | sed -n 's/^source=//p' | head -1)
  if [[ $source == "Unnotarized Developer ID" ]]; then
    note "Gatekeeper: $(printf '%s' "$verdict" | tr '\n' ' ' | sed 's/  */ /g') (expected: not notarized)"
  else
    fail "Gatekeeper says '${source:-$verdict}', not 'Unnotarized Developer ID'"
  fi
  if xcrun stapler validate -q "$app" 2>/dev/null; then warn "the app carries a ticket although it was never notarized here"; else note "no ticket on the app (expected: not notarized)"; fi
fi

# The DMG: its signature, then what someone who opens it sees.
expect "DMG signature" "the DMG's signature does not verify" codesign --verify "$dmg"
dmgDetails=$(codesign --display --verbose=2 "$dmg" 2>&1)
if [[ $mode != dry-run ]]; then
  expect "DMG signed by the app's certificate" "the DMG is signed by '$(leaf_hash "$dmg")', not '$appLeaf'" test "$(leaf_hash "$dmg")" = "$appLeaf"
  expect "DMG timestamp" "the DMG's signature has no secure timestamp" like "$dmgDetails" '*Timestamp=*'
fi
mkdir -p "$tmp/mnt"
# hdiutil, not `diskutil image attach` (macOS 27 calls this form deprecated, but macOS 26 has no diskutil image).
if hdiutil attach -readonly -nobrowse -noautoopen -noverify -mountpoint "$tmp/mnt" "$dmg" > /dev/null 2> "$tmp/attach.err"; then
  mounted="$tmp/mnt"
  expect "DMG holds Dikiz.app" "the DMG has no Dikiz.app at its top" test -d "$mounted/Dikiz.app"
  expect "DMG links Applications" "the DMG's Applications is not a link to /Applications" \
    test "$(readlink "$mounted/Applications" 2>/dev/null || true)" = /Applications
  if [[ -s $mounted/.background/background.tiff ]]; then ok "DMG background art"; else warn "the DMG has no .background/background.tiff (a plain window)"; fi
  if [[ -f $mounted/.DS_Store ]]; then ok "DMG window layout (.DS_Store)"; else note "no .DS_Store: Finder shows a plain window (--layout plain)"; fi
  extra=$(cd "$mounted" && find . -mindepth 1 -maxdepth 1 ! -name Dikiz.app ! -name Applications ! -name .background ! -name .DS_Store \
    ! -name .fseventsd ! -name .Trashes ! -name .VolumeIcon.icns | sed 's|^\./||' | paste -sd' ' -)
  if [[ -n $extra ]]; then warn "the DMG also holds: $extra"; fi
  cdhash() { codesign --display --verbose=3 "$1" 2>&1 | sed -n 's/^CDHash=//p' | head -1; }
  expect "the DMG's app is the verified app (CDHash $(cdhash "$app"))" "the DMG's Dikiz.app is not the app in $dist" \
    same "$(cdhash "$mounted/Dikiz.app")" "$(cdhash "$app")"
  expect "the DMG's app verifies (codesign --deep --strict)" "the DMG's Dikiz.app does not verify" codesign --verify --strict --deep "$mounted/Dikiz.app"
  hdiutil detach -quiet "$mounted" || hdiutil detach -quiet -force "$mounted"
  mounted=""
else
  fail "the DMG does not mount: $(grep -v 'is deprecated' "$tmp/attach.err" | tr '\n' ' ')"
fi

sha=$(shasum -a 256 "$dmg" | awk '{ print $1 }')
length=$(stat -f %z "$dmg")
if [[ -f $feed ]]; then
  if top=$(python3 -I "$scripts/appcast.py" top "$feed" 2> "$tmp/top.err"); then
    field() { printf '%s' "$top" | python3 -I -c 'import json, sys; v = json.load(sys.stdin).get(sys.argv[1]); print("" if v is None else v)' "$1"; }
    appMin=$(info "$app" LSMinimumSystemVersion)
    problems=()
    [[ $(field version) == "$version" ]] || problems+=("version $(field version), not $version")
    [[ $(field build) == "$build" ]] || problems+=("build $(field build), not $build")
    [[ $(field url) == "$dmgURL" ]] || problems+=("url $(field url), not $dmgURL")
    [[ $(field length) == "$length" ]] || problems+=("length $(field length), not the DMG's $length")
    [[ $(field minimumSystemVersion) == "$appMin" ]] || problems+=("minimumSystemVersion $(field minimumSystemVersion), not $appMin")
    [[ $(field newestFirst) == True ]] || problems+=("items not newest first")
    signature=$(field signature)
    [[ -n $signature ]] || problems+=("no sparkle:edSignature")
    if (( ${#problems[@]} )); then
      for p in "${problems[@]}"; do fail "appcast: $p"; done
    else
      ok "appcast top item: $version ($build), the DMG's URL and length, macOS $appMin, $(field items) item(s)"
    fi
    key=$publicKey
    keyName="the app's SUPublicEDKey"
    if [[ -z $key && -n $edPublicKey ]]; then key=$edPublicKey; keyName="the rehearsal's public key (--ed-public-key)"; fi
    if [[ -n $signature && -n $key ]]; then
      if why=$(swift "$scripts/ed25519-verify.swift" "$key" "$dmg" "$signature" 2>&1); then
        ok "EdDSA signature of the DMG verifies against $keyName"
      elif [[ $mode != real && -n $publicKey && -n $edPublicKey ]] &&
           swift "$scripts/ed25519-verify.swift" "$edPublicKey" "$dmg" "$signature" > /dev/null 2>&1; then
        warn "the DMG is signed with the rehearsal key, not the app's SUPublicEDKey (a real release refuses that)"
      else
        fail "EdDSA signature of the DMG does not verify against $keyName: $why"
      fi
    elif [[ -n $signature ]]; then
      if [[ $mode == real ]]; then fail "no SUPublicEDKey to check the EdDSA signature against"; else warn "no public key to check the EdDSA signature against"; fi
    fi
  else
    fail "appcast.xml: $(cat "$tmp/top.err")"
  fi
elif [[ $mode == dry-run ]]; then
  warn "no appcast.xml (a dry run signs the update only with a test key)"
else
  fail "no appcast.xml"
fi

expect "cask version $version" "dikiz.rb is not version $version" grep -q "^  version \"$version\"$" "$cask"
expect "cask sha256 is the DMG's" "dikiz.rb's sha256 is not the DMG's ($sha)" grep -q "^  sha256 \"$sha\"$" "$cask"
expect "cask url in $repo" "dikiz.rb does not download from github.com/$repo" \
  grep -qF "url \"https://github.com/$repo/releases/download/v#{version}/Dikiz-#{version}.dmg\"" "$cask"
expect "cask depends_on arch: :arm64" "dikiz.rb lacks 'depends_on arch: :arm64'" grep -qxF "  depends_on arch: :arm64" "$cask"
# Homebrew's own form, the symbol of the app's minimum macOS (`depends_on macos: :tahoe`, that one or later). The string
# form (">= :tahoe") is deprecated in Homebrew and would one day stop `brew install`.
if brewMacOS=$(python3 -I "$scripts/appcast.py" brew-macos "$(info "$app" LSMinimumSystemVersion)" 2> /dev/null); then
  expect "cask depends_on macos: $brewMacOS" "dikiz.rb lacks the line 'depends_on macos: $brewMacOS'" \
    grep -qxF "  depends_on macos: $brewMacOS" "$cask"
else
  fail "Homebrew has no name for the app's LSMinimumSystemVersion '$(info "$app" LSMinimumSystemVersion)'"
fi
if [[ -d $sparkle ]]; then
  expect "cask auto_updates true (Sparkle)" "dikiz.rb lacks 'auto_updates true'" grep -qxF "  auto_updates true" "$cask"
fi
expect "cask zaps the App Group container" "dikiz.rb does not zap ~/Library/Group Containers/$appGroups" \
  grep -qF "\"~/Library/Group Containers/$appGroups\"" "$cask"
expect "cask zaps the App Group's Application Scripts" "dikiz.rb does not zap ~/Library/Application Scripts/$appGroups" \
  grep -qF "\"~/Library/Application Scripts/$appGroups\"" "$cask"
expect "cask zaps the preferences of $actualID" "dikiz.rb does not zap ~/Library/Preferences/$actualID.plist" \
  grep -qF "\"~/Library/Preferences/$actualID.plist\"" "$cask"
# The 3D switch turns Apple's STL/OBJ/PLY preview off for the user, and macOS keeps that after the app is gone.
expect "cask zap gives Apple's 3D preview back" "dikiz.rb's zap does not run pluginkit -e default -i com.apple.HydraQLPreviewExtension" \
  grep -qF '["-e", "default", "-i", "com.apple.HydraQLPreviewExtension"]' "$cask"
if grep -q '@[A-Z0-9_]*@' "$cask"; then fail "dikiz.rb still has a placeholder"; fi
if command -v ruby > /dev/null; then
  if ruby -c "$cask" > /dev/null 2>&1; then ok "cask is valid Ruby"; else fail "dikiz.rb does not parse"; fi
else
  warn "no ruby here; the cask's syntax was not checked"
fi

if (( failures )); then
  echo "verify-release: $failures problem(s)" >&2
  exit 1
fi
(cd "$dist" && shasum -a 256 "Dikiz-$version.dmg" > SHA256SUMS.txt)
ok "SHA256SUMS.txt written ($sha)"
