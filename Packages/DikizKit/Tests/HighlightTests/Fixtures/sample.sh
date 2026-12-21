#!/usr/bin/env bash
set -euo pipefail

# Build every target.
targets=("ios" "android")
for t in "${targets[@]}"; do
  if [[ -d "build/$t" ]]; then
    echo "skip $t"
  else
    mkdir -p "build/$t" && printf 'built %s\n' "$t"
  fi
done
