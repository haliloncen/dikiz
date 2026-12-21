#!/bin/bash
# The release build of Dikiz.app, signed ad hoc by Xcode and re-signed afterwards by sign-app.sh (release.sh and ci.yml):
# it regenerates the catalog and the Xcode project (scripts/gen-project.sh), builds the Release configuration for arm64
# into its own DerivedData with the version and build number given here, and copies the app to --out. Nothing is
# registered: xcodebuild registers every app it builds with LaunchServices, so exactly that product path is unregistered
# again at once (scripts/build.sh does the same for development builds).
# The platform gate of scripts/build.sh runs on the result: the app and every extension arm64 only, LSMinimumSystemVersion
# MIN_SYSTEM (default 26.0) and minos MIN_SYSTEM.
#
# Usage: scripts/release/build-app.sh --version V --build N --out DIR [--derived DIR] [--config Release]
#   --version V     CFBundleShortVersionString (MARKETING_VERSION), e.g. 1.0.0
#   --build N       CFBundleVersion (CURRENT_PROJECT_VERSION), scripts/release/build-number.sh
#   --out DIR       where Dikiz.app goes (replaced); use a folder named *.noindex so Spotlight leaves it alone
#   --derived DIR   DerivedData (default build/release.noindex/DerivedData, emptied first: a release builds clean)
# Prints the app's path on its last line.
set -euo pipefail
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}

case ${1:-} in
  -h|--help) sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
esac
root=$(cd "$(dirname "$0")/../.." && pwd)
version="" build="" out="" derived="$root/build/release.noindex/DerivedData" config=Release
while (( $# )); do
  case $1 in
    --version) version=${2:?}; shift 2 ;;
    --build) build=${2:?}; shift 2 ;;
    --out) out=${2:?}; shift 2 ;;
    --derived) derived=${2:?}; shift 2 ;;
    --config) config=${2:?}; shift 2 ;;
    *) echo "build-app: unknown option $1" >&2; exit 2 ;;
  esac
done
[[ $version =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ && $build =~ ^[0-9]{1,18}$ && -n $out ]] ||
  { echo "Usage: build-app.sh --version V --build N --out DIR [--derived DIR] [--config Release]" >&2; exit 2; }
minSystem=${MIN_SYSTEM:-26.0}
# The DerivedData folder is emptied first; refuse anything that does not look like one.
[[ $(basename "$derived") == *DerivedData* ]] || { echo "build-app: --derived must be a folder named *DerivedData*: $derived" >&2; exit 2; }

echo "==> Build Dikiz $version ($build), $config, arm64"
"$root/scripts/gen-project.sh"
rm -rf "${derived:?}"
mkdir -p "$derived" "$out"
log="$derived/../xcodebuild-$config.log"
# xcodebuild writes the Xcode project's whole package graph (Sparkle's pin and that graph's originHash) into
# Packages/DikizKit/Package.resolved; scripts/keep-package-resolved.py puts the committed file back when nothing else
# changed, so release.sh sees a clean tree (scripts/build.sh does the same; docs/architecture.md, "Build and registration").
resolved="$root/Packages/DikizKit/Package.resolved"
resolvedSaved=$(mktemp)
cp "$resolved" "$resolvedSaved"
code=0
# CODE_SIGN_IDENTITY=- : Xcode signs ad hoc (no certificate needed on a CI runner, none read from the keychain);
# sign-app.sh then signs every piece with the release identity, inside out.
(cd "$root" && xcodebuild -project Dikiz.xcodeproj -scheme Dikiz -configuration "$config" \
  -derivedDataPath "$derived" -destination 'platform=macOS,arch=arm64' -skipPackagePluginValidation \
  MARKETING_VERSION="$version" CURRENT_PROJECT_VERSION="$build" CODE_SIGN_IDENTITY=- \
  OTHER_CODE_SIGN_FLAGS=--timestamp=none build) > "$log" 2>&1 || code=$?
grep -E "error:|\*\* BUILD" "$log" | sort -u | head -40 || true
python3 -I "$root/scripts/keep-package-resolved.py" "$resolvedSaved" "$resolved" "$root/project.yml" | sed 's/^/   /' || true
rm -f "$resolvedSaved"
product="$derived/Build/Products/$config/Dikiz.app"
# Undo xcodebuild's LaunchServices registration of exactly this product (it registers every app it builds).
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
# Sparkle's Updater.app inside the framework is an app of its own and gets registered with it (scripts/build.sh too).
if [[ -d $product ]]; then
  for nested in "$product"/Contents/Frameworks/*.framework/Versions/*/*.app; do
    [[ -d $nested ]] && { "$lsregister" -u "$nested" 2>/dev/null || true; }
  done
  "$lsregister" -u "$product" 2>/dev/null || true
fi
if (( code )); then echo "build-app: xcodebuild failed (exit $code), full log: $log" >&2; exit "$code"; fi
[[ -d $product ]] || { echo "build-app: no $product" >&2; exit 1; }
rm -rf "${out:?}/Dikiz.app"
ditto "$product" "$out/Dikiz.app"
app="$out/Dikiz.app"

info() { /usr/libexec/PlistBuddy -c "Print :$2" "$1/Contents/Info.plist" 2>/dev/null || true; }
[[ $(info "$app" CFBundleShortVersionString) == "$version" && $(info "$app" CFBundleVersion) == "$build" ]] ||
  { echo "build-app: the app says $(info "$app" CFBundleShortVersionString) ($(info "$app" CFBundleVersion)), not $version ($build)" >&2; exit 1; }

# Platform gate: Apple silicon only, macOS $minSystem and later, the app and every extension.
fail=0
for bundle in "$app" "$app"/Contents/PlugIns/*.appex "$app"/Contents/Extensions/*.appex; do
  [[ -d $bundle ]] || continue
  bin="$bundle/Contents/MacOS/$(info "$bundle" CFBundleExecutable)"
  archs=$(lipo -archs "$bin" 2>/dev/null || echo "?")
  minsys=$(info "$bundle" LSMinimumSystemVersion)
  minos=$(vtool -show-build "$bin" 2>/dev/null | awk '$1 == "minos" { print $2 }' | sort -u | paste -sd, -)
  ok=OK
  if [[ $archs != arm64 || $minsys != "$minSystem" || $minos != "$minSystem" ]]; then ok=FAIL; fail=1; fi
  printf '   %-18s archs=%s LSMinimumSystemVersion=%s minos=%s %s\n' "$(basename "${bundle%.*}")" "$archs" "${minsys:-?}" "${minos:-?}" "$ok"
done
(( fail == 0 )) || { echo "build-app: platform gate failed (arm64 only, macOS $minSystem)" >&2; exit 1; }
echo "$app"
