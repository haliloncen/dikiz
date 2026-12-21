#!/bin/zsh
# Regenerates the PackageKitTests fixtures. Everything is synthetic:
# tiny programs compiled here, made-up identifiers, a throwaway self-signed certificate whose
# private key lives only in a temp dir and is deleted at the end. Never registers anything.
#
#   Packages/DikizKit/Tests/PackageKitTests/Fixtures/_generator/make-fixtures.zsh
#
# Needs: Xcode (clang, codesign, dsymutil), pkgbuild/productbuild, openssl, a JDK (javac, jar),
# the Android SDK (aapt2, android.jar, apksigner, lld). Output: the Fixtures folder.
# Bundle fixtures are stored WITHOUT their real extension (Demo_app, Demo_xcarchive) so nothing
# in the repo looks like an installable app; the tests rename them in a temp dir.
set -euo pipefail
GEN=${0:A:h}
OUT=${GEN:h}
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
SDK=${ANDROID_SDK:-$HOME/Library/Android/sdk}
BT=$(ls -d $SDK/build-tools/* | sort -V | tail -1)
AJAR=$(ls -d $SDK/platforms/android-* | sort -V | head -1)/android.jar
LLD=$BT/lld-bin/lld
JAVA_HOME=${JAVA_HOME:-$(/usr/libexec/java_home)}
PY=(python3 -I $GEN/synth.py)
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
export SOURCE_DATE_EPOCH=1797676200
cd "$W"

mkdir -p $OUT/{pkg,dmg,iso,ipa,apk,bundles,xcarchive,xcodeproj,bin,wasm,vm,pkpass,java}

# ---- throwaway signing identity (synthetic, deleted with $W)
openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -keyout signer.key -out signer.crt \
  -subj "/CN=Dikiz Fixture Signer (TESTTEAM01)/OU=TESTTEAM01/O=Dikiz Fixtures/C=TR" 2>/dev/null
openssl x509 -in signer.crt -outform DER -out signer.der

# ---- C sources
print 'int main(void){return 0;}' > main.c
print 'int dikiz_add(int a,int b){return a+b;}' > lib.c
cat > ent-mac.plist <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>com.apple.security.app-sandbox</key><true/>
<key>com.apple.security.network.client</key><true/>
<key>com.apple.security.files.user-selected.read-only</key><true/>
</dict></plist>
EOF
cat > ent-ios.plist <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>application-identifier</key><string>TESTTEAM01.works.halil.dikiz.demo</string>
<key>com.apple.developer.team-identifier</key><string>TESTTEAM01</string>
<key>aps-environment</key><string>development</string>
<key>get-task-allow</key><true/>
</dict></plist>
EOF

# ---- Mach-O binaries
xcrun clang -arch arm64 -mmacosx-version-min=13.0 -Os -g -c -o main-arm64.o main.c
xcrun clang -arch x86_64 -mmacosx-version-min=13.0 -Os -g -c -o main-x86_64.o main.c
xcrun clang -arch arm64 -mmacosx-version-min=13.0 -o Demo-arm64 main-arm64.o
xcrun clang -arch x86_64 -mmacosx-version-min=13.0 -o Demo-x86_64 main-x86_64.o
xcrun lipo -create Demo-arm64 Demo-x86_64 -output Demo
xcrun dsymutil Demo -o Demo.dSYM
xcrun strip -S Demo
xcrun clang -arch arm64 -arch x86_64 -mmacosx-version-min=13.0 -Os -dynamiclib \
  -install_name @rpath/libdikiz.dylib -current_version 2.5.0 -compatibility_version 2.0.0 \
  -Wl,-rpath,@loader_path/../Frameworks -o libdikiz.dylib lib.c -framework CoreFoundation
codesign --remove-signature libdikiz.dylib
codesign -s - -i works.halil.dikiz.libdikiz libdikiz.dylib
xcrun clang -arch arm64 -c -Os -o dikiz.o lib.c
xcrun ar rcs libdikiz.a dikiz.o
cp libdikiz.dylib dikiz.o libdikiz.a $OUT/bin/
rm -rf $OUT/bin/Demo.dSYM && cp -R Demo.dSYM $OUT/bin/Demo.dSYM

# ---- ELF shared object (aarch64 Linux) with DT_NEEDED entries
print 'int c_stub(void){return 0;}' > stub.c
xcrun clang --target=aarch64-linux-gnu -fPIC -c -O1 -o stub.elf.o stub.c
xcrun clang --target=aarch64-linux-gnu -fPIC -c -O1 -o lib.elf.o lib.c
$LLD -flavor gnu -shared -z max-page-size=4096 -soname libc.so.6 -o libc.so.6 stub.elf.o
$LLD -flavor gnu -shared -z max-page-size=4096 -soname libm.so.6 -o libm.so.6 stub.elf.o
$LLD -flavor gnu -shared -z max-page-size=4096 -soname libdikiz.so.1 -rpath '$ORIGIN' \
  -o libdikiz.so lib.elf.o libc.so.6 libm.so.6 --no-as-needed
cp libdikiz.so $OUT/bin/

# ---- PE (x86-64 Windows) exe + dll with imports and VS_VERSIONINFO
print 'int k32_stub(void){return 0;}' > k.c
print 'int k32_stub(void); int dikiz_add(int,int);\nint mainCRTStartup(void){return k32_stub()+dikiz_add(1,2);}' > exe.c
for f in k lib exe; do xcrun clang --target=x86_64-pc-windows-msvc -c -O1 -o $f.obj $f.c; done
python3 -I $GEN/versionres.py exe.res exe
python3 -I $GEN/versionres.py dll.res dll
$LLD -flavor link /dll /noentry /machine:x64 /export:k32_stub /out:kernel32.dll /implib:kernel32.lib k.obj >/dev/null
$LLD -flavor link /dll /noentry /machine:x64 /export:dikiz_add /out:dikiz.dll /implib:dikiz.lib lib.obj kernel32.lib dll.res >/dev/null
$LLD -flavor link /entry:mainCRTStartup /subsystem:console /machine:x64 /timestamp:1797676200 /out:dikiz.exe exe.obj kernel32.lib dikiz.lib exe.res >/dev/null
cp dikiz.exe dikiz.dll $OUT/bin/

# ---- icons
$PY png icon-120.png 120 40,110,220 cgbi
$PY png icon-180.png 180 40,110,220 cgbi
$PY png mac-icon.png 128 220,90,40
$PY png and-48.png 48 61,220,132
$PY png and-144.png 144 61,220,132
$PY png logo.png 50 255,255,255
$PY png strip.png 64 230,120,30
$PY png screenshot.png 160 30,30,60

# ---- macOS app bundle (ad-hoc signed, hardened runtime, one embedded extension dir)
APP=Demo_app
mkdir -p $APP/Contents/{MacOS,Resources,PlugIns/DemoWidget.appex/Contents,Frameworks/DikizCore.framework/Versions/A/Resources}
cp Demo $APP/Contents/MacOS/Demo
mkdir -p Demo.iconset && cp mac-icon.png Demo.iconset/icon_128x128.png && iconutil -c icns Demo.iconset -o $APP/Contents/Resources/AppIcon.icns
cat > $APP/Contents/Info.plist <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Demo</string>
<key>CFBundleIdentifier</key><string>works.halil.dikiz.demo</string>
<key>CFBundleName</key><string>Demo</string>
<key>CFBundleDisplayName</key><string>Dikiz Demo</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.4.2</string>
<key>CFBundleVersion</key><string>142</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
<key>NSHumanReadableCopyright</key><string>Synthetic test data, public domain.</string>
<key>SUFeedURL</key><string>https://example.invalid/appcast.xml</string>
<key>NSCameraUsageDescription</key><string>Synthetic usage string.</string>
</dict></plist>
EOF
cat > $APP/Contents/PlugIns/DemoWidget.appex/Contents/Info.plist <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>works.halil.dikiz.demo.widget</string>
<key>CFBundleName</key><string>DemoWidget</string>
<key>CFBundlePackageType</key><string>XPC!</string>
<key>CFBundleShortVersionString</key><string>1.4.2</string>
</dict></plist>
EOF
cat > $APP/Contents/Frameworks/DikizCore.framework/Versions/A/Resources/Info.plist <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>works.halil.dikiz.core</string>
<key>CFBundleName</key><string>DikizCore</string>
<key>CFBundlePackageType</key><string>FMWK</string>
<key>CFBundleShortVersionString</key><string>3.1</string>
</dict></plist>
EOF
ln -s A $APP/Contents/Frameworks/DikizCore.framework/Versions/Current
ln -s Versions/Current/Resources $APP/Contents/Frameworks/DikizCore.framework/Resources
codesign --remove-signature $APP/Contents/MacOS/Demo
codesign -s - $APP/Contents/PlugIns/DemoWidget.appex
codesign -s - $APP/Contents/Frameworks/DikizCore.framework
codesign -s - -o runtime --entitlements ent-mac.plist -i works.halil.dikiz.demo $APP
rm -rf $OUT/bundles/Demo_app && cp -R $APP $OUT/bundles/Demo_app

# generic bundle (.bundle/.plugin/.kext share the layout)
B=Demo_bundle
mkdir -p $B/Contents
cat > $B/Contents/Info.plist <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>works.halil.dikiz.plugin</string>
<key>CFBundleName</key><string>Demo Plugin</string>
<key>CFBundlePackageType</key><string>BNDL</string>
<key>CFBundleShortVersionString</key><string>0.9</string>
<key>CFBundleVersion</key><string>9</string>
</dict></plist>
EOF
rm -rf $OUT/bundles/Demo_bundle && cp -R $B $OUT/bundles/Demo_bundle

# ---- xcarchive (app stored as Demo_app, tests rename)
XA=Demo_xcarchive
mkdir -p $XA/Products/Applications $XA/dSYMs
cp -R $APP $XA/Products/Applications/Demo_app
cp -R Demo.dSYM $XA/dSYMs/Demo.app.dSYM
cat > $XA/Info.plist <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>ApplicationProperties</key><dict>
 <key>ApplicationPath</key><string>Applications/Demo.app</string>
 <key>Architectures</key><array><string>arm64</string><string>x86_64</string></array>
 <key>CFBundleIdentifier</key><string>works.halil.dikiz.demo</string>
 <key>CFBundleShortVersionString</key><string>1.4.2</string>
 <key>CFBundleVersion</key><string>142</string>
 <key>SigningIdentity</key><string>Apple Development: Fixture Person (TESTTEAM01)</string>
 <key>Team</key><string>TESTTEAM01</string>
</dict>
<key>ArchiveVersion</key><integer>2</integer>
<key>CreationDate</key><date>2026-12-19T10:30:00Z</date>
<key>Name</key><string>Demo</string>
<key>SchemeName</key><string>Demo</string>
<key>Comment</key><string>Synthetic archive for tests</string>
</dict></plist>
EOF
rm -rf $OUT/xcarchive/Demo_xcarchive && cp -R $XA $OUT/xcarchive/Demo_xcarchive

# ---- iOS app (.ipa) with CgBI icons, embedded profile (CMS) and signed arm64 binary
xcrun -sdk iphoneos clang -arch arm64 -mios-version-min=17.0 -Os -o DemoIOS main.c
mkdir -p ipa/Payload/Demo.app
cp DemoIOS ipa/Payload/Demo.app/Demo
cp icon-120.png ipa/Payload/Demo.app/AppIcon60x60@2x.png
cp icon-180.png ipa/Payload/Demo.app/AppIcon60x60@3x.png
cat > ios-info.plist <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Demo</string>
<key>CFBundleIdentifier</key><string>works.halil.dikiz.demo</string>
<key>CFBundleName</key><string>Demo</string>
<key>CFBundleDisplayName</key><string>Dikiz Demo</string>
<key>CFBundleShortVersionString</key><string>2.0.1</string>
<key>CFBundleVersion</key><string>57</string>
<key>MinimumOSVersion</key><string>17.0</string>
<key>UIDeviceFamily</key><array><integer>1</integer><integer>2</integer></array>
<key>CFBundleIcons</key><dict><key>CFBundlePrimaryIcon</key><dict>
 <key>CFBundleIconFiles</key><array><string>AppIcon60x60</string></array>
 <key>CFBundleIconName</key><string>AppIcon</string></dict></dict>
<key>CFBundleURLTypes</key><array><dict><key>CFBundleURLSchemes</key><array><string>dikizdemo</string></array></dict></array>
<key>NSCameraUsageDescription</key><string>Synthetic camera usage string.</string>
<key>UIRequiredDeviceCapabilities</key><array><string>arm64</string></array>
</dict></plist>
EOF
plutil -convert binary1 -o ipa/Payload/Demo.app/Info.plist ios-info.plist
cat > profile.plist <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>AppIDName</key><string>Dikiz Demo</string>
<key>CreationDate</key><date>2026-12-01T09:00:00Z</date>
<key>ExpirationDate</key><date>2049-12-01T09:00:00Z</date>
<key>Name</key><string>Dikiz Demo Development</string>
<key>TeamIdentifier</key><array><string>TESTTEAM01</string></array>
<key>TeamName</key><string>Dikiz Fixtures</string>
<key>UUID</key><string>00000000-1111-2222-3333-444444444444</string>
<key>Platform</key><array><string>iOS</string></array>
<key>ProvisionedDevices</key><array><string>00008110-000000000000001E</string><string>00008110-000000000000002E</string></array>
<key>Entitlements</key><dict>
 <key>application-identifier</key><string>TESTTEAM01.works.halil.dikiz.demo</string>
 <key>aps-environment</key><string>development</string>
 <key>get-task-allow</key><true/>
</dict>
</dict></plist>
EOF
openssl cms -sign -in profile.plist -signer signer.crt -inkey signer.key -outform DER -nodetach -binary \
  -out ipa/Payload/Demo.app/embedded.mobileprovision
codesign --remove-signature ipa/Payload/Demo.app/Demo
codesign -s - --entitlements ent-ios.plist -i works.halil.dikiz.demo ipa/Payload/Demo.app
(cd ipa && rm -f ../Demo.ipa && zip -qrX ../Demo.ipa Payload)
cp Demo.ipa $OUT/ipa/Demo.ipa

# ---- Android: apk (binary XML + resources.arsc, v1/v2 signed), aab (proto), xapk
mkdir -p and/res/values and/res/mipmap-mdpi and/res/mipmap-xxhdpi and/res/mipmap-anydpi-v26 and/res/drawable and/res/values-tr
cp and-48.png and/res/mipmap-mdpi/ic_launcher.png
cp and-144.png and/res/mipmap-xxhdpi/ic_launcher.png
cat > and/res/values/strings.xml <<'EOF'
<resources><string name="app_name">Dikiz Demo</string></resources>
EOF
cat > and/res/values-tr/strings.xml <<'EOF'
<resources><string name="app_name">Dikiz Deneme</string></resources>
EOF
cat > and/res/values/colors.xml <<'EOF'
<resources><color name="ic_bg">#FF3DDC84</color></resources>
EOF
cat > and/res/drawable/ic_fg.xml <<'EOF'
<shape xmlns:android="http://schemas.android.com/apk/res/android" android:shape="oval"><solid android:color="#FFFFFFFF"/></shape>
EOF
cat > and/res/mipmap-anydpi-v26/ic_launcher.xml <<'EOF'
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
  <background android:drawable="@color/ic_bg"/><foreground android:drawable="@drawable/ic_fg"/>
</adaptive-icon>
EOF
cat > and/AndroidManifest.xml <<'EOF'
<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="works.halil.dikiz.demo">
  <uses-permission android:name="android.permission.INTERNET"/>
  <uses-permission android:name="android.permission.CAMERA"/>
  <uses-feature android:name="android.hardware.camera" android:required="false"/>
  <application android:label="@string/app_name" android:icon="@mipmap/ic_launcher">
    <activity android:name=".MainActivity" android:exported="true">
      <intent-filter><action android:name="android.intent.action.MAIN"/><category android:name="android.intent.category.LAUNCHER"/></intent-filter>
    </activity>
    <service android:name=".SyncService" android:exported="false"/>
  </application>
</manifest>
EOF
$BT/aapt2 compile --dir and/res -o res.zip
$BT/aapt2 link -o unsigned.apk -I $AJAR --manifest and/AndroidManifest.xml res.zip \
  --min-sdk-version 24 --target-sdk-version 35 --version-code 42 --version-name 4.2.0
$BT/aapt2 link --proto-format -o proto.zip -I $AJAR --manifest and/AndroidManifest.xml res.zip \
  --min-sdk-version 24 --target-sdk-version 35 --version-code 42 --version-name 4.2.0
print -n 'dex\n035\0' > classes.dex
mkdir -p lib/arm64-v8a lib/x86_64 && cp libdikiz.so lib/arm64-v8a/libdemo.so && cp libdikiz.so lib/x86_64/libdemo.so
zip -qX unsigned.apk classes.dex lib/arm64-v8a/libdemo.so lib/x86_64/libdemo.so
$BT/zipalign -f 4 unsigned.apk aligned.apk
$JAVA_HOME/bin/keytool -genkeypair -keystore ks.p12 -storetype PKCS12 -storepass fixture -keypass fixture \
  -alias fixture -dname "CN=Dikiz Fixture, O=Dikiz Fixtures, C=TR" -keyalg EC -validity 3650 >/dev/null 2>&1
JAVA_HOME=$JAVA_HOME PATH=$JAVA_HOME/bin:$PATH $BT/apksigner sign --ks ks.p12 --ks-pass pass:fixture \
  --v1-signing-enabled true --v2-signing-enabled true --out demo.apk aligned.apk
cp demo.apk $OUT/apk/demo.apk
mkdir -p aab/base/manifest aab/base/dex aab/base/lib/arm64-v8a
(cd aab/base && unzip -q ../../proto.zip && mv AndroidManifest.xml manifest/AndroidManifest.xml)
cp classes.dex aab/base/dex/classes.dex
cp libdikiz.so aab/base/lib/arm64-v8a/libdemo.so
print -n '\x0a\x06\x0a\x041.17' > aab/BundleConfig.pb
(cd aab && rm -f ../demo.aab && zip -qrX ../demo.aab BundleConfig.pb base)
cp demo.aab $OUT/apk/demo.aab
mkdir -p xapk
cp demo.apk xapk/works.halil.dikiz.demo.apk
cp and-144.png xapk/icon.png
cat > xapk/manifest.json <<'EOF'
{"xapk_version":2,"package_name":"works.halil.dikiz.demo","name":"Dikiz Demo","version_code":"42","version_name":"4.2.0","min_sdk_version":"24","target_sdk_version":"35","permissions":["android.permission.INTERNET","android.permission.CAMERA"],"split_apks":[{"file":"works.halil.dikiz.demo.apk","id":"base"}],"total_size":12345}
EOF
(cd xapk && rm -f ../demo.xapk && zip -qrX ../demo.xapk manifest.json icon.png works.halil.dikiz.demo.apk)
cp demo.xapk $OUT/apk/demo.xapk

# ---- installer packages
mkdir -p pkgroot/Demo.app/Contents/MacOS pkgroot/share/doc pkgscripts
cp $APP/Contents/Info.plist pkgroot/Demo.app/Contents/Info.plist
print '#!/bin/sh\necho demo' > pkgroot/Demo.app/Contents/MacOS/Demo
print 'Read me' > pkgroot/share/doc/README.txt
chmod +x pkgroot/Demo.app/Contents/MacOS/Demo
print '#!/bin/sh\n# synthetic fixture script, never run by Dikiz\necho "post install for $1"\nexit 0' > pkgscripts/postinstall
print '#!/bin/sh\necho preinstall' > pkgscripts/preinstall
chmod +x pkgscripts/*
pkgbuild --quiet --root pkgroot --identifier works.halil.dikiz.fixture.component --version 1.2.3 \
  --install-location /Library/DikizFixture --scripts pkgscripts --ownership recommended --timestamp=none component-raw.pkg
productbuild --quiet --package component-raw.pkg --identifier works.halil.dikiz.fixture --version 1.2.3 product-raw.pkg
$PY scrub-xar component-raw.pkg $OUT/pkg/component.pkg
$PY scrub-xar product-raw.pkg $OUT/pkg/product.pkg
$PY xar-sign product-raw.pkg $OUT/pkg/signed.pkg signer.der

# ---- disk images
openssl cms -sign -in /dev/null -signer signer.crt -inkey signer.key -outform DER -binary -out dmg-sig.der 2>/dev/null
# Wrap the CMS blob in a code-signing SuperBlob (magic 0xfade0cc0) with one CMS slot (0x10000).
python3 -I -c '
import struct,sys
cms=open("dmg-sig.der","rb").read()
blob=struct.pack(">II",0xfade0b01,8+len(cms))+cms
sb=struct.pack(">III",0xfade0cc0,12+8+len(blob),1)+struct.pack(">II",0x10000,20)+blob
open("dmg-sig.bin","wb").write(sb)'
$PY udif $OUT/dmg/udzo.dmg --signature-file dmg-sig.bin
# Real sparse formats from hdiutil (no filesystem, so nothing is attached or mounted).
hdiutil create -quiet -size 3m -layout NONE -type SPARSE disk 2>/dev/null
cp disk.sparseimage $OUT/dmg/disk.sparseimage
hdiutil create -quiet -size 3m -layout NONE -type SPARSEBUNDLE Demo 2>/dev/null
SB=$OUT/dmg/Demo_sparsebundle
rm -rf $SB && cp -R Demo.sparsebundle $SB && rm -f $SB/lock
print -n 'x' > $SB/bands/0
$PY iso $OUT/iso/joliet.iso
$PY gpt $OUT/iso/gpt.img
$PY mbr $OUT/iso/mbr.img

# ---- Xcode project and workspace
XP=$OUT/xcodeproj/Demo_xcodeproj
rm -rf $XP && mkdir -p $XP/xcshareddata/xcschemes
cp $GEN/project.pbxproj $XP/project.pbxproj
cat > $XP/xcshareddata/xcschemes/Demo.xcscheme <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion = "2700" version = "1.7"><BuildAction parallelizeBuildables = "YES"/></Scheme>
EOF
cat > $XP/xcshareddata/xcschemes/DemoWidget.xcscheme <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion = "2700" version = "1.7"><BuildAction parallelizeBuildables = "YES"/></Scheme>
EOF
WS=$OUT/xcodeproj/Demo_xcworkspace
rm -rf $WS && mkdir -p $WS
cat > $WS/contents.xcworkspacedata <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<Workspace version = "1.0">
   <FileRef location = "group:Demo.xcodeproj"></FileRef>
   <Group location = "container:" name = "Libraries">
      <FileRef location = "group:Libraries/Core.xcodeproj"></FileRef>
   </Group>
   <FileRef location = "group:Pods/Pods.xcodeproj"></FileRef>
</Workspace>
EOF

# ---- WebAssembly
$PY wasm $OUT/wasm/demo.wasm
cp $GEN/demo.wat $OUT/wasm/demo.wat

# ---- VM bundles and appliances
U=$OUT/vm/Demo_utm
rm -rf $U && mkdir -p $U/Data
cp $GEN/utm-config.plist $U/config.plist
cp screenshot.png $U/screenshot.png
$PY qcow2 $U/Data/7E1B6A42-0000-4000-8000-0000000000AA.qcow2
V=$OUT/vm/Demo_vmwarevm
rm -rf $V && mkdir -p $V
cp $GEN/demo.vmx $V/Demo.vmx
P=$OUT/vm/Demo_pvm
rm -rf $P && mkdir -p $P
cp $GEN/config.pvs $P/config.pvs
cp $GEN/demo.ovf $OUT/vm/demo.ovf
$PY ova $OUT/vm/demo.ova $GEN/demo.ovf

# ---- Wallet pass (signed with the throwaway certificate)
mkdir -p pass
cp $GEN/pass.json pass/pass.json
cp icon-120.png pass/icon.png && $PY png pass/icon.png 58 230,120,30
cp logo.png pass/logo.png
$PY png pass/strip.png 96 230,120,30
python3 -I -c '
import hashlib,json,os
files=sorted(f for f in os.listdir("pass"))
json.dump({f: hashlib.sha1(open("pass/"+f,"rb").read()).hexdigest() for f in files}, open("pass/manifest.json","w"), indent=1, sort_keys=True)'
openssl cms -sign -in pass/manifest.json -signer signer.crt -inkey signer.key -outform DER -binary -out pass/signature
(cd pass && rm -f ../demo.pkpass && zip -qrX ../demo.pkpass pass.json manifest.json signature icon.png logo.png strip.png)
cp demo.pkpass $OUT/pkpass/demo.pkpass

# ---- Java
mkdir -p jsrc/works/halil/dikiz jcls
cp $GEN/Main.java jsrc/works/halil/dikiz/Main.java
$JAVA_HOME/bin/javac --release 11 -g:none -d jcls jsrc/works/halil/dikiz/Main.java
cp jcls/works/halil/dikiz/Main.class $OUT/java/Main.class
print 'Manifest-Version: 1.0\nMain-Class: works.halil.dikiz.Main\nImplementation-Title: Dikiz Demo\nImplementation-Version: 3.0.0\nCreated-By: make-fixtures.zsh' > manifest.mf
(cd jcls && rm -f ../demo.jar && $JAVA_HOME/bin/jar --create --file ../demo.jar --manifest ../manifest.mf --date=2026-12-19T10:30:00Z works)
cp demo.jar $OUT/java/demo.jar

# Second part: derived from the files above, needs no certificate (can be run alone).
"$GEN/make-derived.zsh"

print "fixtures written to $OUT"
