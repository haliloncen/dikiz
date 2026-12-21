#!/bin/bash
# Sends one file to Apple's notary service, waits, and fails loudly unless Apple says "Accepted": notarytool's own exit
# code is not enough to go by, so its JSON answer is read, and on any other answer Apple's log is fetched and printed.
# With --staple, the ticket is stapled to the given item and checked (docs/ci.md). release.sh calls it in a real release.
#
# Usage: scripts/release/notarize.sh <file.zip|file.dmg|file.pkg> [--staple PATH] [--dry-run]
#   --staple PATH   after acceptance: xcrun stapler staple PATH, then xcrun stapler validate PATH (an .app, .dmg, .pkg;
#                   a .zip cannot carry a ticket, so a zipped app is stapled as the .app)
#   --dry-run       print the commands, send nothing (works without credentials)
# Credentials, the first that is set:
#   NOTARY_KEY (path of the App Store Connect API key, AuthKey_<ID>.p8), NOTARY_KEY_ID, NOTARY_ISSUER (the issuer ID;
#   leave it empty for an individual key)                                                      — CI
#   NOTARY_PROFILE (a keychain profile from `xcrun notarytool store-credentials`, default dikiz) — the owner's Mac
#   NOTARY_TIMEOUT (default 45m): how long to wait for Apple's answer
# Adapted from Zembil (preview/scripts/ci/notarize.sh).
set -euo pipefail
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}

file="" staple="" dryRun=0
while (( $# )); do
  case $1 in
    --staple) staple=${2:?--staple needs a path}; shift 2 ;;
    --dry-run) dryRun=1; shift ;;
    -h|--help) sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) echo "notarize: unknown option $1" >&2; exit 2 ;;
    *) [[ -z $file ]] || { echo "notarize: one file" >&2; exit 2; }; file=$1; shift ;;
  esac
done
[[ -n $file ]] || { echo "Usage: $(basename "$0") <file> [--staple PATH] [--dry-run]" >&2; exit 2; }
[[ -f $file ]] || { echo "notarize: no file $file" >&2; exit 1; }
[[ -z $staple || -e $staple ]] || { echo "notarize: nothing to staple at $staple" >&2; exit 1; }

if [[ -n ${NOTARY_KEY:-} ]]; then
  [[ $dryRun == 1 || -f $NOTARY_KEY ]] || { echo "notarize: NOTARY_KEY is not a file" >&2; exit 1; }
  : "${NOTARY_KEY_ID:?notarize: NOTARY_KEY needs NOTARY_KEY_ID}"
  auth=(--key "$NOTARY_KEY" --key-id "$NOTARY_KEY_ID")
  [[ -n ${NOTARY_ISSUER:-} ]] && auth+=(--issuer "$NOTARY_ISSUER")
  shown="--key $NOTARY_KEY --key-id <set>${NOTARY_ISSUER:+ --issuer <set>}"
else
  auth=(--keychain-profile "${NOTARY_PROFILE:-dikiz}")
  shown="--keychain-profile ${NOTARY_PROFILE:-dikiz}"
fi
timeout=${NOTARY_TIMEOUT:-45m}

echo "==> Notarize ${file##*/}"
if (( dryRun )); then
  echo "   (dry run, not run) xcrun notarytool submit $file $shown --wait --timeout $timeout --output-format json"
  echo "   (dry run, not run) on any status but Accepted: xcrun notarytool log <id> $shown, then exit 1"
  if [[ -n $staple ]]; then
    echo "   (dry run, not run) xcrun stapler staple $staple && xcrun stapler validate $staple"
  fi
  exit 0
fi

answer=$(mktemp "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/notary.XXXXXX")
trap 'rm -f "$answer"' EXIT
code=0
xcrun notarytool submit "$file" "${auth[@]}" --wait --timeout "$timeout" --output-format json > "$answer" || code=$?
field() { plutil -extract "$1" raw -o - -- "$answer" 2>/dev/null || true; }
id=$(field id) status=$(field status) message=$(field message)
echo "   id ${id:-?}, status ${status:-?} (notarytool exit $code)${message:+: $message}"
if [[ $status != Accepted ]]; then
  echo "notarize: Apple did not accept ${file##*/} (status '${status:-none}')" >&2
  [[ -n $status ]] || sed 's/^/   notarytool: /' "$answer" >&2
  if [[ -n $id ]]; then
    echo "   Apple's log:" >&2
    xcrun notarytool log "$id" "${auth[@]}" >&2 || true
  fi
  exit 1
fi

if [[ -n $staple ]]; then
  xcrun stapler staple "$staple"
  xcrun stapler validate "$staple"
fi
