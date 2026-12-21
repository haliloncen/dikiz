#!/bin/zsh
# Register a built app's extensions with LaunchServices/PlugInKit and reset Quick Look (generators,
# thumbnail cache, thumbnail agent).
#   scripts/register.sh <path/to/Dikiz.app>
# Changes Finder previews/thumbnails on this Mac. Undo: scripts/unregister.sh <same path>.
# Keep one registered copy at a time; builds never register.
set -euo pipefail
APP=${1:?usage: register.sh <path/to/Dikiz.app>}
APP=${APP:A}
LSREG=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
echo "== before"; pluginkit -m -v 2>/dev/null | grep "works.halil.dikiz" || echo "(none)"
"$LSREG" -f -R "$APP"
for appex in "$APP"/Contents/PlugIns/*.appex; do pluginkit -a "$appex"; done
# Explicitly elect them (use) in case the system left them undecided.
for appex in "$APP"/Contents/PlugIns/*.appex; do
  bid=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$appex/Contents/Info.plist")
  pluginkit -e use -i "$bid" 2>/dev/null || true
done
qlmanage -r >/dev/null 2>&1 || true
qlmanage -r cache >/dev/null 2>&1 || true
# The thumbnail agent remembers per type which provider it picked while it lives; qlmanage -r does not
# reset that and the agent ignores SIGTERM. launchd starts a fresh one on the next request, and a fresh agent
# picks Dikiz for the types it claims (macOS 27.3). The app does the same on its first launch per version.
killall -9 com.apple.quicklook.ThumbnailsAgent 2>/dev/null || true
sleep 2
echo "== after"; pluginkit -m -v 2>/dev/null | grep "works.halil.dikiz" || echo "(none)"
