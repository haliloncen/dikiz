#!/bin/bash
# Prints the next build number (CFBundleVersion): the UTC minute as YYYYMMDDHHMM. Sparkle offers a build only when its
# number is greater than the running one's, so a number is never smaller than or equal to one given before it: when two
# builds fall in the same minute (or the clock went back), the second is the previous one plus one.
# Adapted from Zembil (preview/scripts/build-number.sh), rewritten for bash 3.2.
#
# Usage: scripts/release/build-number.sh [PREVIOUS ...]   (BUILD_NOW=YYYYMMDDHHMM stands in for the clock, for tests)
set -euo pipefail

case ${1:-} in
  -h|--help) sed -n '2,7p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
esac
now=${BUILD_NOW:-$(date -u +%Y%m%d%H%M)}
[[ $now =~ ^[0-9]{12}$ ]] || { echo "build-number: not a YYYYMMDDHHMM: $now" >&2; exit 1; }
next=$now
for previous in "$@"; do
  # Anything that is not a plain number (an old "6", a "-", an empty answer) is compared as it is or ignored.
  [[ $previous =~ ^[0-9]{1,18}$ ]] || continue
  if (( previous >= next )); then next=$(( previous + 1 )); fi
done
echo "$next"
