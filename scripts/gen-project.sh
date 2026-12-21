#!/bin/zsh
# Regenerates catalog outputs and the Xcode project (Dikiz.xcodeproj, git-ignored).
set -euo pipefail
ROOT=${0:A:h:h}
"$ROOT/scripts/gen-catalog"
cd "$ROOT"
xcodegen generate --quiet --spec project.yml
echo "generated $ROOT/Dikiz.xcodeproj"
