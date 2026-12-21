#!/bin/zsh
# Undo scripts/register.sh: remove the extensions from PlugInKit, unregister the app from
# LaunchServices, give the 3D previews back to Apple and reset Quick Look (server, thumbnail cache,
# thumbnail agent).
#   scripts/unregister.sh <path/to/Dikiz.app>
set -euo pipefail
APP=${1:?usage: unregister.sh <path/to/Dikiz.app>}
APP=${APP:A}
LSREG=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
echo "== before"; pluginkit -m -v 2>/dev/null | grep "works.halil.dikiz" || echo "(none)"
if [[ -d "$APP" ]]; then
  for appex in "$APP"/Contents/PlugIns/*.appex; do pluginkit -r "$appex" 2>/dev/null || true; done
  "$LSREG" -u "$APP" 2>/dev/null || true
fi
# The app's "Preview STL, OBJ and PLY files with Dikiz" switch ignores Apple's Hydra preview for this user,
# and that election outlives the app: without Dikiz, STL/OBJ/PLY would have no preview at all.
pluginkit -e default -i com.apple.HydraQLPreviewExtension 2>/dev/null || true
qlmanage -r >/dev/null 2>&1 || true
qlmanage -r cache >/dev/null 2>&1 || true
# The thumbnail agent remembers per type which provider it picked while it lives (and ignores SIGTERM).
killall -9 com.apple.quicklook.ThumbnailsAgent 2>/dev/null || true
sleep 2
echo "== after"; pluginkit -m -v 2>/dev/null | grep "works.halil.dikiz" || echo "(none)"
