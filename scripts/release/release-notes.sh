#!/bin/bash
# Finds the release notes of a version, for release.sh (--notes) and the GitHub release (docs/ci.md):
#   1. docs/release-notes/<version>.md, when it is in the checkout (the usual way: written before tagging);
#   2. else the message of the annotated tag (`git tag -a v1.0.0 -m …`), without its signature block;
#   3. else nothing: an error, or with --placeholder (dry runs only) a one-line stand-in.
#
# Usage: scripts/release/release-notes.sh <version> --out FILE [--tag TAG] [--placeholder] [--dry-run]
#   --tag TAG       the tag to read (default v<version>); fetch it first in CI, checkout may leave it lightweight:
#                   git fetch --force origin "refs/tags/TAG:refs/tags/TAG"
#   --placeholder   when there are no notes, write "Rehearsal of Dikiz <version>." instead of failing
#   --dry-run       say which source would be used and show its first lines; write nothing
# Inside Actions it writes source=file|tag|placeholder to $GITHUB_OUTPUT.
# Adapted from Zembil (preview/scripts/ci/release-notes.sh).
set -euo pipefail

repo=$(cd "$(dirname "$0")/../.." && pwd)
version="" out="" tag="" placeholder=0 dryRun=0
while (( $# )); do
  case $1 in
    --out) out=${2:?--out needs a file}; shift 2 ;;
    --tag) tag=${2:?--tag needs a tag}; shift 2 ;;
    --placeholder) placeholder=1; shift ;;
    --dry-run) dryRun=1; shift ;;
    -h|--help) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) echo "release-notes: unknown option $1" >&2; exit 2 ;;
    *) [[ -z $version ]] || { echo "release-notes: one version" >&2; exit 2; }; version=$1; shift ;;
  esac
done
[[ $version =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] || { echo "Usage: $(basename "$0") <version, e.g. 1.0.0> --out FILE [--tag TAG] [--placeholder] [--dry-run]" >&2; exit 2; }
[[ -n $out || $dryRun == 1 ]] || { echo "release-notes: --out FILE is required" >&2; exit 2; }
tag=${tag:-v$version}

file="$repo/docs/release-notes/$version.md"
from="" text=""
if [[ -s $file ]]; then
  from="file"
  text=$(cat "$file")
elif [[ $(git -C "$repo" cat-file -t "refs/tags/$tag" 2>/dev/null || true) == tag ]]; then
  # An annotated tag: its message, without a PGP or SSH signature block.
  text=$(git -C "$repo" tag -l --format='%(contents)' "$tag" | sed -e '/^-----BEGIN PGP SIGNATURE-----$/,$d' -e '/^-----BEGIN SSH SIGNATURE-----$/,$d')
  if [[ -n ${text//[[:space:]]/} ]]; then from="tag"; fi
fi
if [[ -z $from ]]; then
  if (( placeholder )); then
    from="placeholder"
    text="Rehearsal of Dikiz $version."
  else
    echo "release-notes: no notes for $version: write docs/release-notes/$version.md, or tag with a message (git tag -a $tag -m …)" >&2
    exit 1
  fi
fi

case $from in
  file) echo "   release notes: docs/release-notes/$version.md" ;;
  tag) echo "   release notes: the message of tag $tag" ;;
  placeholder) echo "   release notes: none for $version; a placeholder (rehearsal only)" ;;
esac
if (( dryRun )); then
  printf '%s\n' "$text" | head -5 | sed 's/^/     | /'
  echo "   (dry run) nothing written"
else
  mkdir -p "$(dirname "$out")"
  printf '%s\n' "$text" > "$out"
fi
if [[ -n ${GITHUB_OUTPUT:-} ]]; then echo "source=$from" >> "$GITHUB_OUTPUT"; fi
