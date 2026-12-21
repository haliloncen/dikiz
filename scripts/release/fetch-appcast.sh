#!/bin/bash
# Fetches the published appcast (docs/ci.md, "Where the appcast lives"): the appcast.xml asset of the GitHub release
# marked Latest (GET repos/OWNER/NAME/releases/latest: never a draft or a pre-release; the one release.yml marks
# --latest, the same one GitHub shows as Latest). Each release carries its own appcast.xml (that release on top of the
# ten before it), so this one file is what https://dikiz.halil.works/appcast.xml must serve. pages.yml puts it into the
# site; release.yml adds the next release to it.
#
# Usage: scripts/release/fetch-appcast.sh --repo OWNER/NAME --out FILE [--dry-run]
#   --dry-run   print the gh commands, fetch nothing (no token needed)
# Needs gh with GH_TOKEN (contents: read is enough). No published release yet (the endpoint answers 404): nothing is
# written, "none" is printed and the exit code is 0. A Latest release without appcast.xml, a file that is not a Sparkle
# appcast, or any other API error: exit 1, so that the site is never published without the feed once there is one.
# Inside Actions it writes found=true|false and tag=… to $GITHUB_OUTPUT.
# Adapted from Zembil (preview/scripts/ci/fetch-appcast.sh).
set -euo pipefail

repo="" out="" dryRun=0
while (( $# )); do
  case $1 in
    --repo) repo=${2:?--repo needs OWNER/NAME}; shift 2 ;;
    --out) out=${2:?--out needs a file}; shift 2 ;;
    --dry-run) dryRun=1; shift ;;
    -h|--help) sed -n '2,14p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "fetch-appcast: unknown argument $1" >&2; exit 2 ;;
  esac
done
[[ $repo =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ && -n $out ]] || { echo "Usage: $(basename "$0") --repo OWNER/NAME --out FILE [--dry-run]" >&2; exit 2; }

output() { if [[ -n ${GITHUB_OUTPUT:-} ]]; then echo "$1" >> "$GITHUB_OUTPUT"; fi; }

echo "==> Published appcast of $repo"
if (( dryRun )); then
  echo "   (dry run, not run) gh api repos/$repo/releases/latest --jq .tag_name   (404: no published release, no feed)"
  echo "   (dry run, not run) gh release download <tag> --repo $repo --pattern appcast.xml --dir <temp>"
  echo "   (dry run, not run) check: Sparkle appcast, first item's version = <tag> without v, an EdDSA signature; copy to $out"
  output "found=false"
  exit 0
fi

dir=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/appcast.XXXXXX")
trap 'rm -rf "$dir"' EXIT
# The Latest release; a 404 means there is none yet. Anything else that fails (a token, the network) stops the run.
if ! tag=$(gh api "repos/$repo/releases/latest" --jq .tag_name 2> "$dir/api-error"); then
  if grep -q 'HTTP 404' "$dir/api-error"; then
    tag=""
  else
    cat "$dir/api-error" >&2
    echo "fetch-appcast: could not read the latest release of $repo" >&2
    exit 1
  fi
fi
if [[ -z $tag ]]; then
  echo "   none: no published release yet"
  output "found=false"
  exit 0
fi
if ! gh release download "$tag" --repo "$repo" --pattern appcast.xml --dir "$dir"; then
  echo "fetch-appcast: release $tag has no appcast.xml (every release from release.yml carries one)" >&2
  exit 1
fi

python3 -I - "$dir/appcast.xml" "${tag#v}" <<'PY'
import sys
import xml.etree.ElementTree as ET

path, version = sys.argv[1], sys.argv[2]
SPARKLE = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
try:
    root = ET.parse(path).getroot()
except ET.ParseError as error:
    sys.exit(f"fetch-appcast: appcast.xml is not well-formed XML: {error}")
items = root.findall("./channel/item")
if root.tag != "rss" or not items:
    sys.exit("fetch-appcast: appcast.xml is not an RSS feed with items")
first = items[0]
short = first.findtext(f"{SPARKLE}shortVersionString")
enclosure = first.find("enclosure")
if short != version:
    sys.exit(f"fetch-appcast: the feed's newest item is {short}, the release is {version}")
if enclosure is None or not enclosure.get(f"{SPARKLE}edSignature"):
    sys.exit("fetch-appcast: the newest item has no EdDSA signature")
print(f"   {len(items)} item(s), newest {short} (build {first.findtext(f'{SPARKLE}version')})")
PY

mkdir -p "$(dirname "$out")"
cp "$dir/appcast.xml" "$out"
echo "   $tag → $out"
output "found=true"
output "tag=$tag"
