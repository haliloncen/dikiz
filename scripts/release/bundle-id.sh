#!/bin/bash
# Prints the app's bundle identifier as the project sources declare it, without building: PRODUCT_BUNDLE_IDENTIFIER of
# the app target (App/target.yml), with a $(VAR) or ${VAR} in it resolved from Config/*.xcconfig; if the target does not
# set it, the first PRODUCT_BUNDLE_IDENTIFIER of Config/*.xcconfig. release.yml's prepare job compares it with the
# release id (vars.BUNDLE_ID) before anyone is asked to approve; the built app is checked again by verify-release.sh,
# which reads the id from the app itself.
#
# Usage: scripts/release/bundle-id.sh [REPO ROOT]   (default: this checkout)
# Exit 1 with a message on stderr when no identifier can be read.
set -euo pipefail

case ${1:-} in
  -h|--help) sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
esac
root=${1:-$(cd "$(dirname "$0")/../.." && pwd)}
target="$root/App/target.yml"

# The value of KEY in "KEY: value" (YAML) or "KEY = value" (xcconfig) lines, quotes and trailing comments removed.
value_in() {  # value_in <file> <key> <separator regex>
  [[ -f $1 ]] || return 0
  sed -n -E "s/^[[:space:]]*$2[[:space:]]*$3[[:space:]]*//p" "$1" | head -1 |
    sed -E -e 's/[[:space:]]+(#|\/\/).*$//' -e 's/^["'\'']//' -e 's/["'\'']$//' -e 's/[[:space:]]+$//'
}
xcconfig_value() {  # the first definition of $1 in Config/*.xcconfig
  local file v
  for file in "$root"/Config/*.xcconfig; do
    [[ -f $file ]] || continue
    v=$(value_in "$file" "$1" '=')
    if [[ -n $v ]]; then echo "$v"; return 0; fi
  done
  return 0
}

id=$(value_in "$target" PRODUCT_BUNDLE_IDENTIFIER ':')
[[ -n $id ]] || id=$(xcconfig_value PRODUCT_BUNDLE_IDENTIFIER)
# Resolve build-setting references, a few levels deep at most.
for _ in 1 2 3 4; do
  if [[ $id =~ \$[\(\{]([A-Za-z0-9_]+)[\)\}] ]]; then
    var=${BASH_REMATCH[1]}
    val=$(xcconfig_value "$var")
    [[ -n $val ]] || { echo "bundle-id: $id uses \$($var), which no Config/*.xcconfig defines" >&2; exit 1; }
    id=${id/\$(${var})/$val}
    id=${id/\$\{${var}\}/$val}
  else
    break
  fi
done
if [[ -z $id || $id == *'$'* ]]; then
  echo "bundle-id: cannot read the app's PRODUCT_BUNDLE_IDENTIFIER from App/target.yml or Config/*.xcconfig" >&2
  exit 1
fi
echo "$id"
