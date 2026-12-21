#!/bin/bash
# Prints the folder of Sparkle's command-line tools (sign_update, generate_keys), finding or fetching them first.
# release.sh signs the DMG with sign_update; the owner makes and exports the update key with generate_keys (docs/ci.md,
# One-time setup). The tools do not depend on how the app embeds Sparkle.framework, so they are pinned here on their own:
# Sparkle's Swift Package Manager archive of SPARKLE_VERSION, checked against SPARKLE_SHA256 (the checksum SwiftPM pins
# for that release) before anything in it is used.
# Adapted from Zembil (release.yml "Resolve packages" and release.sh's SPARKLE_BIN).
#
# Usage: scripts/release/sparkle-tools.sh [--dry-run]
# Looks, in this order, for a folder holding an executable sign_update:
#   1. SPARKLE_BIN;
#   2. the artifacts SwiftPM or Xcode already resolved for this checkout (build/**/SourcePackages/artifacts/sparkle and
#      Packages/DikizKit/.build/artifacts/sparkle), when they are the pinned version;
#   3. SPARKLE_CACHE (default $RUNNER_TEMP or $TMPDIR, dikiz-sparkle-<version>), filled from SwiftPM's own download cache
#      (~/Library/Caches/org.swift.swiftpm/artifacts) when it holds the archive, else downloaded from GitHub.
# --dry-run prints where it would look and what it would fetch, and fetches nothing.
set -euo pipefail

SPARKLE_VERSION=${SPARKLE_VERSION:-2.11.0}
SPARKLE_SHA256=${SPARKLE_SHA256:-f5328479d1cc4474e22ee872b4bba05f1db736490aedf9edfa50cf07f98a6c15}
dryRun=0
case ${1:-} in
  --dry-run) dryRun=1 ;;
  -h|--help) sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
  "") ;;
  *) echo "sparkle-tools: unknown option $1" >&2; exit 2 ;;
esac

root=$(cd "$(dirname "$0")/../.." && pwd)
url="https://github.com/sparkle-project/Sparkle/releases/download/$SPARKLE_VERSION/Sparkle-for-Swift-Package-Manager.zip"
cache=${SPARKLE_CACHE:-${RUNNER_TEMP:-${TMPDIR:-/tmp}}}
cache="${cache%/}/dikiz-sparkle-$SPARKLE_VERSION"
swiftpmCache="$HOME/Library/Caches/org.swift.swiftpm/artifacts/$(printf '%s' "$url" | sed 's/[^A-Za-z0-9]/_/g')"

usable() { [[ -n $1 && -x $1/sign_update ]]; }

if [[ -n ${SPARKLE_BIN:-} ]]; then
  usable "$SPARKLE_BIN" || { echo "sparkle-tools: SPARKLE_BIN=$SPARKLE_BIN has no executable sign_update" >&2; exit 1; }
  echo "$SPARKLE_BIN"
  exit 0
fi

# What a resolved package left behind, if it is the pinned release (its Sparkle.framework says which one it is).
for candidate in "$root"/build/*/SourcePackages/artifacts/sparkle/Sparkle/bin \
                 "$root"/build/*/*/SourcePackages/artifacts/sparkle/Sparkle/bin \
                 "$root"/Packages/DikizKit/.build/artifacts/sparkle/Sparkle/bin; do
  usable "$candidate" || continue
  plist=$(find "${candidate%/bin}" -path '*macos*/Sparkle.framework/Versions/B/Resources/Info.plist' 2>/dev/null | head -1)
  have=$( [[ -n $plist ]] && /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist" 2>/dev/null || true)
  if [[ $have == "$SPARKLE_VERSION" ]]; then
    echo "$candidate"
    exit 0
  fi
done

if usable "$cache/bin"; then
  echo "$cache/bin"
  exit 0
fi

if (( dryRun )); then
  {
    echo "   (dry run) no sign_update in SPARKLE_BIN, the resolved packages or $cache/bin"
    if [[ -f $swiftpmCache ]]; then
      echo "   (dry run, not run) copy $swiftpmCache, check SHA-256 $SPARKLE_SHA256, unzip bin/ into $cache"
    else
      echo "   (dry run, not run) curl -fsSL $url, check SHA-256 $SPARKLE_SHA256, unzip bin/ into $cache"
    fi
  } >&2
  echo "$cache/bin"
  exit 0
fi

work=$(mktemp -d "${TMPDIR:-/tmp}/dikiz-sparkle.XXXXXX")
trap 'rm -rf "${work:?}"' EXIT
archive="$work/sparkle.zip"
if [[ -f $swiftpmCache ]]; then
  cp "$swiftpmCache" "$archive"
  from="SwiftPM's cache"
else
  curl -fsSL --retry 3 -o "$archive" "$url"
  from=$url
fi
sum=$(shasum -a 256 "$archive" | awk '{ print $1 }')
if [[ $sum != "$SPARKLE_SHA256" ]]; then
  echo "sparkle-tools: Sparkle $SPARKLE_VERSION from $from has SHA-256 $sum, not $SPARKLE_SHA256" >&2
  exit 1
fi
mkdir -p "$work/x"
unzip -q "$archive" 'bin/*' -d "$work/x"
usable "$work/x/bin" || { echo "sparkle-tools: the archive has no bin/sign_update" >&2; exit 1; }
rm -rf "${cache:?}"
mkdir -p "$(dirname "$cache")"
mv "$work/x" "$cache"
echo "   Sparkle $SPARKLE_VERSION tools from $from (SHA-256 checked) in $cache/bin" >&2
echo "$cache/bin"
