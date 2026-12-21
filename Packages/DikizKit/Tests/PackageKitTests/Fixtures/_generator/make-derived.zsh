#!/bin/zsh
# PackageKitTests fixtures that are the same on every run: derived from the files written by
# make-fixtures.zsh, or purely synthetic. Running it alone leaves certificates, UUIDs and the
# other goldens untouched. Needs Xcode only.
#
#   Packages/DikizKit/Tests/PackageKitTests/Fixtures/_generator/make-derived.zsh
set -euo pipefail
GEN=${0:A:h}
OUT=${GEN:h}
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
export ZERO_AR_DATE=1
PY=(python3 -I $GEN/synth.py)
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
cd "$W"

# ---- iOS archive: the app of Demo.ipa (flat bundle, icon PNGs next to Info.plist)
XA=DemoIOS_xcarchive
mkdir -p ipa $XA/Products/Applications
(cd ipa && unzip -q $OUT/ipa/Demo.ipa)
cp -R ipa/Payload/Demo.app $XA/Products/Applications/Demo_app
cat > $XA/Info.plist <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>ApplicationProperties</key><dict>
 <key>ApplicationPath</key><string>Applications/Demo.app</string>
 <key>Architectures</key><array><string>arm64</string></array>
 <key>CFBundleIdentifier</key><string>works.halil.dikiz.demo</string>
 <key>CFBundleShortVersionString</key><string>2.0.1</string>
 <key>CFBundleVersion</key><string>57</string>
 <key>SigningIdentity</key><string>Apple Development: Fixture Person (TESTTEAM01)</string>
 <key>Team</key><string>TESTTEAM01</string>
</dict>
<key>ArchiveVersion</key><integer>2</integer>
<key>CreationDate</key><date>2026-12-19T10:30:00Z</date>
<key>Name</key><string>Demo</string>
<key>SchemeName</key><string>Demo</string>
</dict></plist>
PLIST
rm -rf $OUT/xcarchive/$XA && cp -R $XA $OUT/xcarchive/$XA

# ---- universal static library: a fat file whose slices are ar archives
print 'int dikiz_add(int a,int b){return a+b;}' > add.c
print 'int dikiz_mul(int a,int b){return a*b;}' > mul.c
for arch in arm64 x86_64; do
  mkdir -p $arch
  for f in add mul; do xcrun clang -arch $arch -mmacosx-version-min=13.0 -Os -c -o $arch/$f.o $f.c; done
  (cd $arch && xcrun ar rcs lib.a add.o mul.o)
done
xcrun lipo -create arm64/lib.a x86_64/lib.a -output $OUT/bin/libdikiz-universal.a

$PY encrypted $OUT/dmg/encrypted.dmg
$PY floppy $OUT/iso/floppy.img
$PY component $OUT/wasm/component.wasm
$PY bzip2-xar $OUT/pkg/component.pkg $OUT/pkg/bzip2.pkg
$PY localised-pass $OUT/pkpass/localised.pkpass

print "derived fixtures written to $OUT"
