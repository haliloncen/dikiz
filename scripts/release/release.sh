#!/bin/bash
# Makes a release of Dikiz and uploads nothing (docs/ci.md): the release build, signed inside out with Developer ID and
# the hardened runtime, notarized and stapled; the DMG, signed, notarized and stapled; the DMG's EdDSA signature for
# Sparkle, checked against the app's own SUPublicEDKey; the appcast with this release on top of the published one; the
# Homebrew cask. Everything lands in dist/<version>/. On GitHub, release.yml runs it and publishes the result; by hand,
# the last lines it prints are the owner's own steps, never run here.
# Adapted from Zembil (preview/scripts/release.sh), rewritten for bash 3.2 and an Xcode project with extensions.
#
# Usage: scripts/release/release.sh <version> [options]
#   --dry-run            no Apple, no certificate: signed ad hoc, nothing sent to Apple, the commands that need Apple
#                        printed instead; the update signed only with --ed-key-file (a throwaway key)
#   --unnotarized        a local rehearsal with the real certificate: Developer ID with a secure timestamp, inside out,
#                        but nothing sent to Apple (Gatekeeper then says "Unnotarized Developer ID", as it should)
#   --notes FILE         the release notes, Markdown (default docs/release-notes/<version>.md; rehearsals without notes
#                        get a one-line placeholder)
#   --appcast FILE       the published appcast.xml to add this release to (default: a new feed with this release only)
#   --ed-key-file FILE   sign the update with this private EdDSA key file (CI: the release secret; rehearsals: a key
#                        from test-ed-key.swift). Default in a real release: the login keychain's, --account
#   --account NAME       the keychain account of the update key (default works.halil.dikiz)
#   --ed-public-key KEY  rehearsals only: the throwaway key's public half, to check the signature against while the app
#                        carries no SUPublicEDKey yet
#   --identity ID        the Developer ID: a certificate's SHA-1 (40 hex digits) or its full name, which is turned into
#                        its SHA-1 (default: the first "Developer ID Application:" of the keychain)
#   --app PATH           package this build of Dikiz.app (version <version>) instead of building one; it is signed again,
#                        inside out (sign-app.sh)
#   --build N            the build number (default scripts/release/build-number.sh, above the appcast's newest)
#   --out DIR            where it goes (default dist/<version>, dist/<version>-unnotarized, dist/<version>-dry-run)
#   --keep N             releases kept in the appcast (default 10)
# Environment: GITHUB_REPO (default haliloncen/dikiz), TAP (default haliloncen/tap), BUNDLE_ID (the id the app must
#   carry, default works.halil.dikiz), FEED_URL (default https://dikiz.halil.works/appcast.xml), DMG_LAYOUT (plain, the
#   default, or finder: only on a CI runner), SPARKLE_BIN (scripts/release/sparkle-tools.sh); for notarization
#   NOTARY_KEY, NOTARY_KEY_ID, NOTARY_ISSUER (CI: the App Store Connect team key) or NOTARY_PROFILE (default dikiz, a
#   keychain profile), NOTARY_TIMEOUT (scripts/release/notarize.sh).
set -euo pipefail
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}

scripts=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$scripts/../.." && pwd)
# The Homebrew tap, in this one place: "user/name" is the repository github.com/user/homebrew-name.
TAP=${TAP:-haliloncen/tap}
GITHUB_REPO=${GITHUB_REPO:-haliloncen/dikiz}
FEED_URL=${FEED_URL:-https://dikiz.halil.works/appcast.xml}
BUNDLE_ID=${BUNDLE_ID:-works.halil.dikiz}
export NOTARY_PROFILE=${NOTARY_PROFILE:-dikiz}
tapRepo="${TAP%%/*}/homebrew-${TAP#*/}"

version="" mode=real notes="" appcast="" keyFile="" account=works.halil.dikiz edPublicKey="" identity="" prebuilt=""
build="" out="" keep=10
while (( $# )); do
  case $1 in
    --dry-run) mode=dry-run; shift ;;
    --unnotarized) mode=unnotarized; shift ;;
    --notes) notes=${2:?}; shift 2 ;;
    --appcast) appcast=${2:?}; shift 2 ;;
    --ed-key-file) keyFile=${2:?}; shift 2 ;;
    --account) account=${2:?}; shift 2 ;;
    --ed-public-key) edPublicKey=${2:?}; shift 2 ;;
    --identity) identity=${2:?}; shift 2 ;;
    --app) prebuilt=${2%/}; shift 2 ;;
    --build) build=${2:?}; shift 2 ;;
    --out) out=${2:?}; shift 2 ;;
    --keep) keep=${2:?}; shift 2 ;;
    -h|--help) sed -n '2,36p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) echo "release: unknown option $1" >&2; exit 2 ;;
    *) [[ -z $version ]] || { echo "release: one version" >&2; exit 2; }; version=$1; shift ;;
  esac
done
[[ $version =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] || { echo "Usage: release.sh <version, e.g. 1.0.0> [--dry-run|--unnotarized] [options]" >&2; exit 2; }
[[ -z $build || $build =~ ^[0-9]{1,18}$ ]] || { echo "release: --build must be a number" >&2; exit 2; }
[[ -z $appcast || -f $appcast ]] || { echo "release: no appcast at $appcast" >&2; exit 1; }
[[ -z $keyFile || -f $keyFile ]] || { echo "release: no key file at $keyFile" >&2; exit 1; }
[[ -z $prebuilt || -d $prebuilt ]] || { echo "release: no app at $prebuilt" >&2; exit 1; }
if [[ -n $edPublicKey && $mode == real ]]; then
  echo "release: --ed-public-key is for rehearsals; a real release checks against the app's SUPublicEDKey" >&2
  exit 2
fi
case $mode in
  real) out=${out:-$root/dist/$version} ;;
  *) out=${out:-$root/dist/$version-$mode} ;;
esac
mkdir -p "$(dirname "$out")"
out="$(cd "$(dirname "$out")" && pwd)/$(basename "$out")"

step() { printf '\033[1m==> %s\033[0m\n' "$*"; }
# What needs Apple: run in a real release, printed otherwise.
outward() {
  if [[ $mode == real ]]; then "$@"; else echo "   ($mode, not run) $*"; fi
}

tmp=$(mktemp -d "${TMPDIR:-/tmp}/dikiz-release.XXXXXX")
app=""
# `codesign --verify --deep` (sign-app.sh) registers a Developer ID-signed app with LaunchServices: on the way out,
# exactly the copy in the release folder is taken out again, so that it never competes with the installed Dikiz.
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
finish() {
  if [[ -n $app && -d $app && -x $lsregister ]]; then "$lsregister" -u "$app" > /dev/null 2>&1 || true; fi
  rm -rf "${tmp:?}"
}
trap finish EXIT

notes=${notes:-$root/docs/release-notes/$version.md}
if [[ ! -s $notes ]]; then
  if [[ $mode == real ]]; then
    echo "release: no release notes: $notes (scripts/release/release-notes.sh finds them in CI)" >&2
    exit 1
  fi
  printf 'Rehearsal of Dikiz %s.\n' "$version" > "$tmp/notes.md"
  notes="$tmp/notes.md"
fi

# A rehearsal may be repeated: its folder is replaced. A real release never overwrites one.
if [[ -e $out ]]; then
  if [[ $mode != real && -f $out/.dikiz-rehearsal ]]; then
    rm -rf "${out:?}"
  else
    echo "release: $out exists; move it away first" >&2
    exit 1
  fi
fi
mkdir -p "$out"
if [[ $mode != real ]]; then touch "$out/.dikiz-rehearsal"; fi

# Checked before the long build: Sparkle's sign_update (on a fresh checkout nothing has fetched it yet).
sparkleBin=""
if [[ -n $keyFile || $mode == real ]]; then
  step "Sparkle's tools"
  sparkleBin=$("$scripts/sparkle-tools.sh")
  echo "   $sparkleBin"
fi

step "Identity"
found=$(security find-identity -v -p codesigning 2>/dev/null | grep -E '^ *[0-9]+\) [0-9A-F]{40} "Developer ID Application: ' | head -1 || true)
if [[ $mode == dry-run ]]; then
  echo "   Developer ID in the keychain: $( [[ -n $found ]] && echo yes || echo none); a dry run signs ad hoc"
  identity="-"
  timestamp=()
else
  if [[ -z $identity ]]; then
    identity=$(printf '%s\n' "$found" | sed -n 's/^ *[0-9]*) \([0-9A-F]\{40\}\) .*/\1/p')
    [[ -n $identity ]] || { echo "release: no \"Developer ID Application:\" identity in the keychain" >&2; exit 1; }
  elif [[ ! $identity =~ ^[0-9A-Fa-f]{40}$ ]]; then
    # codesign reads a name in its arguments as Mac Roman unless the user's CoreFoundation text encoding is UTF-8, which
    # a CI runner (and `env -i`) does not have: the "Ö" in the certificate's name then matches no certificate (Zembil's
    # first v1.0.0 run). So codesign always gets the certificate's SHA-1, and sign-app.sh checks every piece against it.
    want=$identity
    identity=$(security find-identity -v -p codesigning | awk -v want="$want" '{ h = $2; sub(/^ *[0-9]+\) [0-9A-F]+ "/, ""); sub(/"$/, ""); if ($0 == want) { print h; exit } }')
    [[ -n $identity ]] || { echo "release: no identity named \"$want\"; give its SHA-1 (security find-identity -v -p codesigning)" >&2; exit 1; }
  fi
  identity=$(printf '%s' "$identity" | tr '[:lower:]' '[:upper:]')
  identities=$(security find-identity -v -p codesigning)
  [[ $identities == *" $identity \"Developer ID Application: "* ]] ||
    { echo "release: $identity is not a valid \"Developer ID Application:\" identity in the keychain" >&2; exit 1; }
  echo "   Developer ID Application, certificate SHA-1 $identity"
  timestamp=(--timestamp)
fi

newestBuild=""
if [[ -n $appcast ]]; then
  newestBuild=$(python3 -I "$scripts/appcast.py" newest "$appcast" | awk '{ print $1 }')
  echo "   published appcast: newest build ${newestBuild:-none}"
fi

step "Build"
app="$out/Dikiz.app"
if [[ -n $prebuilt ]]; then
  ditto "$prebuilt" "$app"
  echo "   $prebuilt"
else
  if [[ -z $build ]]; then
    if [[ -n $newestBuild ]]; then build=$("$scripts/build-number.sh" "$newestBuild"); else build=$("$scripts/build-number.sh"); fi
  fi
  "$scripts/build-app.sh" --version "$version" --build "$build" --out "$tmp/build.noindex" --derived "$tmp/build.noindex/DerivedData" > "$tmp/build.log" 2>&1 ||
    { cat "$tmp/build.log" >&2; exit 1; }
  sed 's/^/   /' "$tmp/build.log" | grep -v '^   /' | tail -25
  ditto "$tmp/build.noindex/Dikiz.app" "$app"
fi

step "Sign inside out"
code=0
"$scripts/sign-app.sh" "$app" "$identity" ${timestamp[@]+"${timestamp[@]}"} > "$tmp/sign.log" 2>&1 || code=$?
grep -v ': replacing existing signature$' "$tmp/sign.log" || true
if (( code )); then echo "release: sign-app.sh failed (exit $code)" >&2; exit "$code"; fi

info() { /usr/libexec/PlistBuddy -c "Print :$1" "$app/Contents/Info.plist" 2>/dev/null || true; }
build=$(info CFBundleVersion) bundleID=$(info CFBundleIdentifier) minSystem=$(info LSMinimumSystemVersion)
[[ $(info CFBundleShortVersionString) == "$version" ]] || { echo "release: the app's version is $(info CFBundleShortVersionString), not $version" >&2; exit 1; }
[[ $build =~ ^[0-9]{1,18}$ ]] || { echo "release: CFBundleVersion is not a build number: $build" >&2; exit 1; }
[[ $bundleID == "$BUNDLE_ID" ]] || { echo "release: the app's bundle identifier is ${bundleID:-missing}, not $BUNDLE_ID (BUNDLE_ID)" >&2; exit 1; }
[[ -n $minSystem ]] || { echo "release: the app has no LSMinimumSystemVersion" >&2; exit 1; }
if [[ -n $newestBuild ]] && (( build <= newestBuild )); then
  echo "release: build $build is not newer than the appcast's newest ($newestBuild); Sparkle would never offer it" >&2
  exit 1
fi
publicKey=""
if [[ -d $app/Contents/Frameworks/Sparkle.framework ]]; then
  [[ $(info SUFeedURL) == "$FEED_URL" ]] || { echo "release: SUFeedURL is '$(info SUFeedURL)', not $FEED_URL" >&2; exit 1; }
  publicKey=$(info SUPublicEDKey)
  [[ -n $publicKey ]] || { echo "release: the app has no SUPublicEDKey; it would accept no update" >&2; exit 1; }
elif [[ $mode == real ]]; then
  echo "release: the app carries no Sparkle.framework; 1.0.0 must be able to update itself" >&2
  exit 1
else
  echo "   note: no Sparkle.framework in the app yet (a real release refuses that)"
fi
commit=$(git -C "$root" rev-parse --short=12 HEAD 2>/dev/null || echo unknown)
if ! git -C "$root" diff --quiet HEAD -- 2>/dev/null; then
  # Which files: a build step that writes a committed file shows here, not only as a refusal.
  git -C "$root" status --short --untracked-files=no 2>&1 | sed 's/^/   changed: /' >&2 || true
  if [[ $mode == real ]]; then echo "release: uncommitted changes in $root; commit first" >&2; exit 1; fi
  commit="$commit-dirty"
  echo "   note: built from uncommitted changes ($commit); a real release refuses that"
fi
echo "   Dikiz $version ($build), $bundleID, $commit, macOS $minSystem or later"

step "Notarize the app"
if [[ $mode == real ]]; then
  ditto -c -k --keepParent "$app" "$tmp/Dikiz-notarize.zip"
  "$scripts/notarize.sh" "$tmp/Dikiz-notarize.zip" --staple "$app"
  spctl --assess --type execute --verbose=2 "$app"
else
  outward "$scripts/notarize.sh" "<Dikiz.app zipped>" --staple "$app"
fi

step "DMG"
dmg="$out/Dikiz-$version.dmg"
"$scripts/make-dmg.sh" "$app" "$dmg" --identity "$identity" ${timestamp[@]+"${timestamp[@]}"} --layout "${DMG_LAYOUT:-plain}"
if [[ $mode == real ]]; then
  "$scripts/notarize.sh" "$dmg" --staple "$dmg"
else
  outward "$scripts/notarize.sh" "$dmg" --staple "$dmg"
fi
# Everything below reads the final DMG: stapling changed its bytes.
sha=$(shasum -a 256 "$dmg" | awk '{ print $1 }')
length=$(stat -f %z "$dmg")
echo "   sha256 $sha, $length bytes"

step "Sign the update (EdDSA)"
signature=""
keyArgs=()
if [[ -n $keyFile ]]; then
  keyArgs=(--ed-key-file "$keyFile")
elif [[ $mode == real ]]; then
  keyArgs=(--account "$account")
else
  echo "   ($mode) no --ed-key-file: the update is not signed and no appcast item is made"
fi
if (( ${#keyArgs[@]} )); then
  signature=$("$sparkleBin/sign_update" "${keyArgs[@]}" -p "$dmg")
  "$sparkleBin/sign_update" "${keyArgs[@]}" --verify "$dmg" "$signature" > /dev/null
  # Installed copies check it with the app's own key: a signature made with another key is caught now.
  check=$publicKey checkName="the app's SUPublicEDKey"
  if [[ -z $check && -n $edPublicKey ]]; then check=$edPublicKey checkName="the rehearsal's public key"; fi
  if [[ -z $check ]]; then
    echo "   ($mode) no public key to check the signature against"
  elif why=$(swift "$scripts/ed25519-verify.swift" "$check" "$dmg" "$signature" 2>&1); then
    echo "   signed with sign_update and verified against $checkName"
  elif [[ $mode != real ]]; then
    echo "   ($mode) the signing key is not $checkName ($why); a real release refuses that"
  else
    echo "release: the signing key is not the one the app carries (SUPublicEDKey $publicKey): $why" >&2
    exit 1
  fi
fi

step "Appcast"
feed="$out/appcast.xml"
if [[ $notes != "$out/release-notes.md" ]]; then cp "$notes" "$out/release-notes.md"; fi
notes="$out/release-notes.md"
python3 -I "$scripts/appcast.py" markdown "$notes" > "$out/release-notes.html"
if [[ -n $signature ]]; then
  if [[ -n $appcast ]]; then cp "$appcast" "$feed"; fi
  python3 -I "$scripts/appcast.py" add "$feed" --version "$version" --build "$build" \
    --url "https://github.com/$GITHUB_REPO/releases/download/v$version/Dikiz-$version.dmg" --length "$length" \
    --signature "$signature" --notes-markdown "$notes" --full-notes-link "https://github.com/$GITHUB_REPO/releases/tag/v$version" \
    --commit "$commit" --keep "$keep" --min-system "$minSystem" --feed-link "$FEED_URL" --title Dikiz
  echo "   $feed"
else
  echo "   skipped (no signature)"
fi

step "Homebrew cask"
"$scripts/write-cask.sh" fill --app "$app" --dmg "$dmg" --version "$version" --repo "$GITHUB_REPO" --out "$out/dikiz.rb"
echo "   tap $TAP → github.com/$tapRepo, Casks/dikiz.rb"

echo
printf '\033[1mDikiz %s (%s) is ready in %s. Nothing was uploaded.\033[0m\n' "$version" "$build" "$out"
case $mode in
  dry-run) echo "This was a dry run: signed ad hoc, not notarized." ;;
  unnotarized) echo "This was a rehearsal: signed with Developer ID, not notarized (Gatekeeper refuses it until Apple has seen it)." ;;
esac
check=(--version "$version" --repo "$GITHUB_REPO" --bundle-id "$BUNDLE_ID")
case $mode in dry-run) check+=(--dry-run) ;; unnotarized) check+=(--unnotarized) ;; esac
echo
echo "Check it: $scripts/verify-release.sh \"$out\" ${check[*]}"
if [ "$mode" != real ]; then
  # A rehearsal's files are never published: not notarized, and the update is signed with a throwaway key that no
  # installed copy accepts. The release comes from release.yml (docs/ci.md, "Cutting a release").
  echo
  echo "Never upload these files, not even by hand: the release is made by release.yml (docs/ci.md, \"Cutting a release\")."
  exit 0
fi
cat <<STEPS

The usual way is GitHub: push the tag v$version and approve release.yml twice (docs/ci.md, "Cutting a release"); it
builds, checks and publishes all of this itself. By hand, only when CI cannot, the owner's steps in this order (each needs
the owner's go; the website takes /appcast.xml from the GitHub release marked Latest, so the release must carry
appcast.xml and SHA256SUMS.txt, or every later website and release run stops):
  1. verify-release.sh as above (it writes SHA256SUMS.txt).
  2. GitHub release with all three files, published and marked Latest (the appcast and the cask point at its DMG):
       gh release create v$version "$dmg" "$feed" "$out/SHA256SUMS.txt" --repo $GITHUB_REPO --title "Dikiz $version" \\
         --notes-file "$notes" --latest
  3. Website: gh workflow run pages.yml --ref main --repo $GITHUB_REPO   (it serves that release's appcast.xml at
       $FEED_URL; never commit an appcast.xml to the site)
  4. Homebrew tap $TAP (github.com/$tapRepo), in a checkout of it:
       $scripts/write-cask.sh tap --cask "$out/dikiz.rb" --tap <tap checkout> --commit "dikiz $version"
       git -C <tap checkout> push
  5. Check: brew update && brew install --cask $TAP/dikiz
STEPS
