#!/bin/bash
# A throwaway keychain for one release job (docs/ci.md): the Developer ID Application certificate goes into it, codesign
# finds it there, and `cleanup` deletes it and puts the user's keychain search list back as it was. The login keychain
# is never written to and never made the default.
#
# Usage: scripts/release/keychain.sh setup   [--dry-run]
#        scripts/release/keychain.sh cleanup [--dry-run]
#   --dry-run   print what would run (secrets shown as <set>/<missing>), change nothing; works without any secret
# setup reads:
#   CERTIFICATE_P12_BASE64     the exported certificate and its private key (.p12), base64 (a repository secret)
#   CERTIFICATE_P12_PASSWORD   the .p12's password
#   KEYCHAIN_PATH              default $RUNNER_TEMP/dikiz-signing.keychain-db (or $TMPDIR outside Actions)
#   KEYCHAIN_PASSWORD          default: a random one, made here and never printed
# setup prints the identity ("Developer ID Application: Name (TEAMID)") and, inside Actions, writes identity=…, sha1=… and
# keychain=… to $GITHUB_OUTPUT. cleanup is safe to run twice and after a setup that failed half way.
# Adapted from Zembil (preview/scripts/ci/keychain.sh).
set -euo pipefail

action=${1:-}
dryRun=0
[[ ${2:-} == --dry-run || ${1:-} == --dry-run ]] && dryRun=1
[[ ${1:-} == --dry-run ]] && action=${2:-}
case $action in
  setup|cleanup) ;;
  -h|--help) sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
  *) echo "Usage: $(basename "$0") setup|cleanup [--dry-run]" >&2; exit 2 ;;
esac

tmpRoot=${RUNNER_TEMP:-${TMPDIR:-/tmp}}
keychain=${KEYCHAIN_PATH:-${tmpRoot%/}/dikiz-signing.keychain-db}
# The search list before setup, one path per line, so that cleanup can put it back.
saved="$keychain.search-list"

say() { printf '   %s\n' "$*"; }
set_or_missing() { if [[ -n ${!1:-} ]]; then echo "<set>"; else echo "<missing>"; fi; }
# Runs a command, or in a dry run prints it. The arguments given here never hold a secret: passwords go through
# variables that are expanded only in the real run (see the callers).
run() {
  if (( dryRun )); then say "(dry run, not run) $*"; else "$@"; fi
}

search_list() { security list-keychains -d user | sed -e 's/^[[:space:]]*"//' -e 's/"[[:space:]]*$//'; }

if [[ $action == setup ]]; then
  echo "==> Signing keychain: $keychain"
  if (( dryRun )); then
    say "CERTIFICATE_P12_BASE64 $(set_or_missing CERTIFICATE_P12_BASE64), CERTIFICATE_P12_PASSWORD $(set_or_missing CERTIFICATE_P12_PASSWORD)"
    say "(dry run, not run) security create-keychain -p <random> $keychain"
    say "(dry run, not run) security set-keychain-settings -lut 7200 $keychain"
    say "(dry run, not run) security unlock-keychain -p <random> $keychain"
    say "(dry run, not run) security import <p12 in a 0600 temp file> -k $keychain -f pkcs12 -P <password> -T /usr/bin/codesign -T /usr/bin/security"
    say "(dry run, not run) security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k <random> $keychain"
    say "(dry run, not run) security list-keychains -d user -s $keychain <the current list>   (saved to $saved)"
    say "(dry run, not run) security find-identity -v -p codesigning $keychain   → the first \"Developer ID Application:\""
    say "current user search list (read only):"
    search_list | sed 's/^/     /'
    exit 0
  fi
  : "${CERTIFICATE_P12_BASE64:?keychain: CERTIFICATE_P12_BASE64 is not set (docs/ci.md, secrets)}"
  : "${CERTIFICATE_P12_PASSWORD:?keychain: CERTIFICATE_P12_PASSWORD is not set}"
  [[ ! -e $keychain ]] || { echo "keychain: $keychain exists; run cleanup first" >&2; exit 1; }
  password=${KEYCHAIN_PASSWORD:-$(uuidgen)$(uuidgen)}
  umask 077
  p12=$(mktemp "${tmpRoot%/}/dikiz-cert.XXXXXX")
  trap 'rm -f "$p12"' EXIT
  printf '%s' "$CERTIFICATE_P12_BASE64" | base64 --decode > "$p12"

  search_list > "$saved"
  security create-keychain -p "$password" "$keychain"
  # Locks itself after two hours without use, or on sleep. The longest stretch without codesign in a release job is one
  # notarization wait (NOTARY_TIMEOUT, 40 minutes in release.yml) plus the DMG; two hours leave room for a slower Apple
  # queue and still lock a keychain a forgotten runner would keep. If NOTARY_TIMEOUT goes up, keep this well above it.
  security set-keychain-settings -lut 7200 "$keychain"
  security unlock-keychain -p "$password" "$keychain"
  # Only codesign and security may use the key, not every app (-A would allow all).
  security import "$p12" -k "$keychain" -f pkcs12 -P "$CERTIFICATE_P12_PASSWORD" -T /usr/bin/codesign -T /usr/bin/security > /dev/null
  rm -f "$p12"
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$keychain" > /dev/null
  # Ours first, the rest as they were (the login keychain stays reachable; nothing becomes the default keychain).
  list=("$keychain")
  while IFS= read -r line; do [[ -n $line && $line != "$keychain" ]] && list+=("$line"); done < "$saved"
  security list-keychains -d user -s "${list[@]}"

  found=$(security find-identity -v -p codesigning "$keychain" | grep -E '^ *[0-9]+\) [0-9A-F]{40} "Developer ID Application: ' | head -1 || true)
  identity=$(printf '%s\n' "$found" | sed -n 's/^ *[0-9]*) [0-9A-F]\{40\} "\(.*\)"$/\1/p')
  # codesign gets the certificate's SHA-1, never the name: a name with a non-ASCII letter ("Ö") is read as Mac Roman on a
  # runner and matches no certificate (Zembil's first v1.0.0 run, docs/ci.md, Security notes).
  sha1=$(printf '%s\n' "$found" | sed -n 's/^ *[0-9]*) \([0-9A-F]\{40\}\) .*/\1/p')
  if [[ -z $identity || -z $sha1 ]]; then
    echo "keychain: the .p12 holds no valid \"Developer ID Application:\" identity (expired, or another kind of certificate?)" >&2
    exit 1
  fi
  say "identity: $identity (SHA-1 $sha1)"
  if [[ -n ${GITHUB_OUTPUT:-} ]]; then
    { echo "identity=$identity"; echo "sha1=$sha1"; echo "keychain=$keychain"; } >> "$GITHUB_OUTPUT"
  fi
  exit 0
fi

# cleanup
echo "==> Removing the signing keychain: $keychain"
if [[ -f $saved ]]; then
  restore=()
  while IFS= read -r line; do [[ -n $line && $line != "$keychain" ]] && restore+=("$line"); done < "$saved"
  if (( ${#restore[@]} )); then
    run security list-keychains -d user -s "${restore[@]}"
  fi
  run rm -f "$saved"
else
  # No saved list (setup never got that far, or a dry run): only our keychain leaves the list.
  restore=()
  while IFS= read -r line; do [[ -n $line && $line != "$keychain" ]] && restore+=("$line"); done < <(search_list)
  if (( ${#restore[@]} )); then run security list-keychains -d user -s "${restore[@]}"; fi
fi
if [[ -e $keychain ]]; then
  run security delete-keychain "$keychain"
else
  say "no keychain at $keychain (nothing to delete)"
fi
