#!/bin/zsh
# Build, sign and verify the app.   scripts/build.sh [Debug|Release]
#
# - regenerates catalog outputs and the Xcode project (always)
# - xcodebuild with Developer ID Application signing, hardened runtime, per-target entitlements
# - verifies the seal of every product (app and each appex) after the build: a product left with
#   its old seal (a resource-only change) is dropped and built once more; a second failure stops
# - checks every appex with codesign: sandbox on, App Group, hardened runtime, team, allow-jit only
#   for Code/Diagram, network.client only for the WKWebView hosts Markdown/Diagram/Media
# - checks the platform of the app and every appex: arm64 only, LSMinimumSystemVersion 26.0, minos 26.0
#   (macOS 26 and Apple silicon only)
# - output: build/out.noindex/Dikiz.app   (".noindex": Spotlight/LaunchServices do not
#   auto-register it, so a build never collides with the registered copy)
# Run it to check that everything compiles and signs; it never registers.
set -euo pipefail
CONFIG=${1:-Debug}
ROOT=${0:A:h:h}
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
cd "$ROOT"
"$ROOT/scripts/gen-project.sh"

DERIVED="$ROOT/build/DerivedData.noindex"
OUT="$ROOT/build/out.noindex"
mkdir -p "$OUT"
LOG="$ROOT/build/xcodebuild-$CONFIG.log"
PRODUCTS="$DERIVED/Build/Products/$CONFIG"
# xcodebuild writes the Xcode project's whole package graph (Sparkle's pin and that graph's originHash) into
# Packages/DikizKit/Package.resolved; SwiftPM drops it again. scripts/keep-package-resolved.py puts the committed file
# back when nothing else changed, so a build leaves the tree as it was (docs/architecture.md, "Build and registration").
RESOLVED="$ROOT/Packages/DikizKit/Package.resolved"
RESOLVED_SAVED=$(mktemp -t dikiz-package-resolved)
trap 'rm -f "$RESOLVED_SAVED"' EXIT
keep_resolved() { python3 -I "$ROOT/scripts/keep-package-resolved.py" "$RESOLVED_SAVED" "$RESOLVED" "$ROOT/project.yml" || true; }
run_xcodebuild() {
  cp "$RESOLVED" "$RESOLVED_SAVED"
  set +e
  xcodebuild -project Dikiz.xcodeproj -scheme Dikiz -configuration "$CONFIG" \
    -derivedDataPath "$DERIVED" -destination 'platform=macOS,arch=arm64' \
    -skipPackagePluginValidation build > "$LOG" 2>&1
  rc=$?
  set -e
  keep_resolved
  grep -E "error:|\*\* BUILD" "$LOG" | sort -u | head -40 || true
  [[ $rc == 0 ]] || { echo "error: xcodebuild failed (rc=$rc), full log: $LOG"; exit $rc; }
}
cdhash() { codesign -dvvv "$1" 2>&1 | sed -n 's/^CDHash=//p'; }
# Every product whose seal does not hold: the app, each appex product and each embedded copy.
unsealed() {
  local b
  for b in "$PRODUCTS"/*.appex "$PRODUCTS"/Dikiz.app/Contents/PlugIns/*.appex "$PRODUCTS"/Dikiz.app; do
    [[ -e "$b" ]] || continue
    codesign --verify --strict "$b" >/dev/null 2>&1 || print -r -- "$b"
  done
}
run_xcodebuild
# Xcode's incremental "embed app extensions" copy can keep a stale appex (seen when only
# the entitlements changed). Compare each embedded appex with its freshly signed product;
# drop stale copies and build once more so the embed step runs again.
stale=()
for appex in "$PRODUCTS"/Dikiz.app/Contents/PlugIns/*.appex; do
  [[ "$(cdhash "$appex")" == "$(cdhash "$PRODUCTS/${appex:t}")" ]] || stale+=("$appex")
done
# A resource-only change (a strings table in a module's bundle) leaves the cdhash as it was:
# Xcode copies the new resources into the appex but does not sign it again, so its seal no
# longer matches ("a sealed resource is missing or invalid"). Verify every product; drop each
# one that fails, with its embedded copy and the app, so the next build signs them afresh.
broken=("${(@f)$(unsealed)}")
broken=(${broken:#})
if (( ${#broken} )); then
  echo "re-signing products whose seal does not hold: ${(@)broken#$PRODUCTS/}"
  for b in "${broken[@]}"; do
    stale+=("$b")
    [[ $b == *.appex ]] && stale+=("$PRODUCTS/Dikiz.app/Contents/PlugIns/${b:t}" "$PRODUCTS/${b:t}")
  done
  stale+=("$PRODUCTS/Dikiz.app")
fi
if (( ${#stale} )); then
  stale=(${(u)stale})
  echo "re-embedding stale extensions: ${(@)stale#$PRODUCTS/}"
  for s in "${stale[@]}"; do rm -rf "${s:?}"; done
  run_xcodebuild
fi
APP="$PRODUCTS/Dikiz.app"
[[ -d "$APP" ]] || { echo "error: build failed, no $APP"; exit 1; }
# xcodebuild ALWAYS registers a built macOS app with LaunchServices (swift-build
# "RegisterWithLaunchServices", no setting turns it off), and pkd then picks up its
# extensions. Undo that at once so builds never change Finder: only scripts/register.sh
# registers, and only for the integration copy.
LSREG=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
for appex in "$APP"/Contents/PlugIns/*.appex; do pluginkit -r "$appex" 2>/dev/null || true; done
# Sparkle's Updater.app inside its framework is an app of its own and gets registered with the app (docs/updates.md).
for nested in "$APP"/Contents/Frameworks/*.framework/Versions/*/*.app(N); do "$LSREG" -u "$nested" 2>/dev/null || true; done
"$LSREG" -u "$APP" 2>/dev/null || true
# Still a product whose seal does not hold after the rebuild: stop, naming it (after the
# unregistering above, so a failed build leaves nothing registered).
broken=("${(@f)$(unsealed)}")
broken=(${broken:#})
if (( ${#broken} )); then
  for b in "${broken[@]}"; do echo "error: codesign --verify --strict failed after a rebuild: $b"; codesign --verify --strict "$b" 2>&1 | sed 's/^/  /'; done
  exit 1
fi
rm -rf "$OUT/Dikiz.app"
ditto "$APP" "$OUT/Dikiz.app"
APP="$OUT/Dikiz.app"

# Signature and entitlement gate.
fail=0
codesign --verify --strict --deep "$APP" 2>&1 || { echo "error: codesign verify failed"; fail=1; }
# Each bundle on its own as well, so a failure names the product.
for bundle in "$APP" "$APP"/Contents/PlugIns/*.appex; do
  codesign --verify --strict "$bundle" 2>&1 || { echo "error: codesign --verify --strict failed: ${bundle:t}"; fail=1; }
done
for appex in "$APP"/Contents/PlugIns/*.appex; do
  name=${appex:t:r}
  ents=$(codesign -d --entitlements - --xml "$appex" 2>/dev/null | plutil -convert json -o - - 2>/dev/null || echo '{}')
  info=$(codesign -dv "$appex" 2>&1)
  sandbox=$(print -r -- "$ents" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("com.apple.security.app-sandbox", False))')
  network=$(print -r -- "$ents" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(any(k.startswith("com.apple.security.network") for k in d))')
  jit=$(print -r -- "$ents" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("com.apple.security.cs.allow-jit", False))')
  group=$(print -r -- "$ents" | python3 -c 'import json,sys; print("3XSUL2TZW6.works.halil.dikiz" in json.load(sys.stdin).get("com.apple.security.application-groups", []))')
  runtime=$([[ "$info" == *"runtime"* ]] && echo True || echo False)
  team=$([[ "$info" == *"TeamIdentifier=3XSUL2TZW6"* ]] && echo True || echo False)
  wantjit=False; [[ $name == CodePreview || $name == DiagramPreview ]] && wantjit=True
  srcents=$(plutil -convert json -o - "$ROOT/Extensions/$name/$name.entitlements" 2>/dev/null || echo '{}')
  same=$(python3 -c 'import json,sys; print(json.loads(sys.argv[1]) == json.loads(sys.argv[2]))' "$ents" "$srcents")
  [[ $same == True ]] || { echo "error: $name signed entitlements differ from Extensions/$name/$name.entitlements"; fail=1; }
  # network.client only for the WKWebView hosts (WebKit needs it to launch its helpers).
  wantnet=False; [[ $name == MarkdownPreview || $name == DiagramPreview || $name == MediaPreview ]] && wantnet=True
  ok=OK
  [[ $sandbox == True && $network == $wantnet && $jit == $wantjit && $group == True && $runtime == True && $team == True ]] || { ok=FAIL; fail=1; }
  printf "%-18s sandbox=%s network=%s jit=%s group=%s runtime=%s team=%s %s\n" $name $sandbox $network $jit $group $runtime $team $ok
done
[[ $fail == 0 ]] || { echo "error: signing/entitlement gate failed"; exit 1; }

# Platform gate: Apple silicon only, macOS 26 and later, for the app and every appex.
for bundle in "$APP" "$APP"/Contents/PlugIns/*.appex; do
  plist="$bundle/Contents/Info.plist"
  bin="$bundle/Contents/MacOS/$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$plist")"
  archs=$(lipo -archs "$bin" 2>/dev/null || echo "?")
  minsys=$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$plist" 2>/dev/null || echo "?")
  minos=$(vtool -show-build "$bin" 2>/dev/null | awk '$1 == "minos" { print $2 }' | sort -u | paste -sd, -)
  ok=OK
  [[ $archs == arm64 && $minsys == 26.0 && $minos == 26.0 ]] || { ok=FAIL; fail=1; }
  printf "%-18s archs=%s LSMinimumSystemVersion=%s minos=%s %s\n" ${bundle:t:r} "$archs" "$minsys" "${minos:-?}" $ok
done
[[ $fail == 0 ]] || { echo "error: platform gate failed (arm64 only, macOS 26.0)"; exit 1; }
echo "built $APP ($CONFIG)"
