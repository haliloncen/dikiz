#!/bin/bash
# Pre-publication scan: is this tree fit to be the public repository of Dikiz? Read-only; prints paths, never the
# matched text (a secret is never echoed, nor the private addresses it looks for).
#
# Usage: scripts/prepub-scan.sh [--tree REF] [--release] [--public-email ADDR] [--strict] [--list N]
#   --tree REF           the committed tree to scan (default HEAD); only what is committed counts, as for the cut
#   --release            REF is the release tree: a file of the drop list (docs/publication.md) still in it FAILS.
#                        Without it the drop list is left out of the scan, as the release branch will leave it out
#   --public-email ADDR  the public address of the owner (or PREPUB_PUBLIC_EMAIL); every other address the local
#                        history was written with is private
#   --strict             warnings fail too (exit 1)
#   --list N             paths printed per finding (default 15)
#
# FAIL  a private address of the local history, or its domain (when it is not a public mail provider), or a fixed
#       string from the local deny file $(git rev-parse --git-common-dir)/prepub-deny (one per line; never committed);
#       this Mac's home folder (/Users/<you>/); secret-shaped tokens (private key blocks, cloud and API tokens) outside
#       the tests; files that look like keys or secrets outside the tests' Fixtures/; agent files (.claude/, CLAUDE.md,
#       AGENTS.md); a file over 50 MB; with --release, a file of the drop list
# WARN  secret-shaped tokens and key-like files in tests and samples (fakes on purpose: read each); other /Users/<name>/
#       paths outside the tests; workspace notes (internal decisions, the agents' scratch folders); e-mail addresses
#       that are not on an example domain; files over 5 MB; kept files that point to a dropped file
# Exit: 0 clean (warnings allowed), 1 a FAIL (or a warning with --strict), 2 usage.
set -euo pipefail

usage() { sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//'; }
ref=HEAD release=0 strict=0 list=15 public=${PREPUB_PUBLIC_EMAIL:-}
while (( $# )); do
  case $1 in
    -h|--help) usage; exit 0 ;;
    --tree) ref=${2:?--tree needs a ref}; shift 2 ;;
    --release) release=1; shift ;;
    --public-email) public=${2:?--public-email needs an address}; shift 2 ;;
    --strict) strict=1; shift ;;
    --list) list=${2:?--list needs a number}; shift 2 ;;
    *) echo "prepub-scan: unknown option $1" >&2; exit 2 ;;
  esac
done
repo=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)
tree=$(git -C "$repo" rev-parse --verify --quiet "$ref^{tree}") || { echo "prepub-scan: no tree $ref" >&2; exit 2; }
g() { git -C "$repo" "$@"; }

failures=0 warnings=0
# Called through `report` ($level), which shellcheck cannot follow.
# shellcheck disable=SC2329
fail() { echo "FAIL $*"; failures=$((failures + 1)); }
# shellcheck disable=SC2329
warn() { echo "warn $*"; warnings=$((warnings + 1)); }
# report LEVEL MESSAGE: reads paths on stdin; reports when there are any.
report() {
  local level=$1 message=$2
  grep . > "$scratch/list" || true
  [[ -s $scratch/list ]] || return 0
  local n; n=$(wc -l < "$scratch/list" | tr -d ' ')
  $level "$message ($n)"
  sed 's/^/       /' "$scratch/list" | head -"$list"
  if (( n > list )); then echo "       … and $((n - list)) more"; fi
  return 0
}
scratch=$(mktemp -d "${TMPDIR:-/tmp}/prepub-scan.XXXXXX")
trap 'rm -rf "${scratch:?}"' EXIT

# The drop list: the paths between the drop-list markers of docs/publication.md (in the scanned tree, else here).
notes=$(g show "$tree:docs/publication.md" 2>/dev/null || cat "$repo/docs/publication.md" 2>/dev/null || true)
drops=$(printf '%s\n' "$notes" | sed -n '/<!-- drop-list:start -->/,/<!-- drop-list:end -->/p' |
  grep -E '^[A-Za-z0-9._/-]+$' || true)
g ls-tree -r --name-only "$tree" > "$scratch/all"
: > "$scratch/dropped"
while IFS= read -r d; do
  [[ -n $d ]] || continue
  if [[ $d == */ ]]; then grep -F -- "$d" "$scratch/all" | grep -E "^${d//./\\.}" >> "$scratch/dropped" || true
  else grep -x -F -- "$d" "$scratch/all" >> "$scratch/dropped" || true; fi
done <<< "$drops"
sort -u -o "$scratch/dropped" "$scratch/dropped"
awk 'NR == FNR { dropped[$0] = 1; next } !($0 in dropped)' "$scratch/dropped" "$scratch/all" > "$scratch/kept"
nall=$(wc -l < "$scratch/all" | tr -d ' ') ndrop=$(wc -l < "$scratch/dropped" | tr -d ' ')
echo "==> prepub-scan of $ref ($tree): $nall files; drop list: $(printf '%s\n' "$drops" | grep -c . || true) entries, $ndrop files"

# Pathspecs: the kept files only (the dropped ones excluded), tests and samples separately.
excl=()
while IFS= read -r d; do [[ -n $d ]] && excl+=(":(exclude,top)${d%/}"); done <<< "$drops"
testy='(^|/)(Tests|Fixtures|tests|fixtures)/|^docs/images/samples/'
# grep_tree MODE PATTERN… : paths of kept files that match (MODE -E or -F; -i optional before it).
grep_tree() {
  g grep -I -l "$@" "$tree" -- . ${excl[@]+"${excl[@]}"} 2>/dev/null | sed "s|^$tree:||" || true
}
split_tests() { grep -E "$testy" < "$1" > "$1.tests" || true; grep -v -E "$testy" < "$1" > "$1.rest" || true; }

if (( release )); then
  report fail "files of the drop list are still in the release tree" < "$scratch/dropped"
else
  echo "info the release branch leaves out $ndrop files of the drop list (docs/publication.md); they are not scanned"
fi

# 1. Private addresses of the local history and their domains, and the local deny list.
# github.com: GitHub's own committer (noreply@github.com) on merges made in the web interface; never a company's.
providers='^(gmail\.com|googlemail\.com|icloud\.com|me\.com|mac\.com|outlook\.com|hotmail\.com|live\.com|yahoo\.com|proton\.me|protonmail\.com|users\.noreply\.github\.com|github\.com)$'
g log --all --format='%ae%n%ce' | tr '[:upper:]' '[:lower:]' | sort -u | grep '@' > "$scratch/addresses" || true
if [[ -n $public ]]; then
  grep -v -x -F -- "$(printf '%s' "$public" | tr '[:upper:]' '[:lower:]')" "$scratch/addresses" > "$scratch/private" || true
else
  cp "$scratch/addresses" "$scratch/private"
  echo "info no --public-email: every address of the local history counts as private"
fi
# GitHub's own addresses are nobody's private address: the committer of merges and squashes made on github.com and of the
# merge commit a pull request's checks run on, and the no-reply addresses of GitHub accounts.
grep -v -i -E '^(noreply@github\.com|[^@]+@users\.noreply\.github\.com)$' "$scratch/private" > "$scratch/private.kept" || true
mv "$scratch/private.kept" "$scratch/private"
publicDomain=${public#*@}
i=0
while IFS= read -r address; do
  [[ -n $address ]] || continue
  i=$((i + 1))
  report fail "private address #$i of the local history is in the tree" < <(grep_tree -i -F -e "$address")
  domain=${address#*@}
  if ! [[ $domain =~ $providers ]] && [[ $domain != "$(printf '%s' "$publicDomain" | tr '[:upper:]' '[:lower:]')" ]]; then
    report fail "the domain of private address #$i is in the tree" < <(grep_tree -i -F -e "$domain")
  fi
done < "$scratch/private"
deny="$(g rev-parse --git-common-dir)/prepub-deny"
[[ $deny == /* ]] || deny="$repo/$deny"
if [[ -f $deny ]]; then
  i=0
  while IFS= read -r word; do
    [[ -n $word && $word != \#* ]] || continue
    i=$((i + 1))
    report fail "deny-list entry #$i ($deny) is in the tree" < <(grep_tree -i -F -e "$word")
  done < "$deny"
fi

# 2. This Mac's home folder, and other home folders.
me=$(id -un)
report fail "this Mac's home folder (/Users/$me/)" < <(grep_tree -F -e "/Users/$me/" -e "/Users/$me\"" -e "/home/$me/")
grep_tree -E -e '/Users/[A-Za-z0-9._-]+/' > "$scratch/homes"; split_tests "$scratch/homes"
grep_tree -F -e "/Users/$me/" > "$scratch/mine"
grep -v -x -F -f "$scratch/mine" "$scratch/homes.rest" > "$scratch/homes.other" || true
[[ -s $scratch/mine ]] || cp "$scratch/homes.rest" "$scratch/homes.other"
report warn "other /Users/<name>/ paths outside the tests (read each: a made-up example, or a real machine path?)" < "$scratch/homes.other"

# 3. Secret-shaped tokens. Detection code that names the shapes on purpose is listed in `detectors`.
# scripts/l10n-reviewed.tsv lists the literals of that code (the shapes' names), reviewed as technical text.
detectors='^Packages/DikizKit/Sources/(SecretSniff/|PackageKit/Support/Secrets\.swift|DesignKit/Support/DocSecret\.swift|DataKit/Support/Masking\.swift)|^scripts/(prepub-scan\.sh|l10n-reviewed\.tsv)$'
grep_tree -E \
  -e '-----BEGIN ([A-Z0-9]+ )*PRIVATE KEY( BLOCK)?-----' \
  -e 'AKIA[0-9A-Z]{16}' -e 'ASIA[0-9A-Z]{16}' \
  -e 'gh[pousr]_[A-Za-z0-9]{36}' -e 'github_pat_[A-Za-z0-9_]{40,}' \
  -e 'xox[baprs]-[A-Za-z0-9-]{10,}' -e 'AIza[0-9A-Za-z_-]{35}' \
  -e '(sk|rk)_live_[0-9A-Za-z]{20,}' -e 'sk-ant-[A-Za-z0-9_-]{20,}' -e 'sk-(proj-)?[A-Za-z0-9]{40,}' \
  -e 'npm_[A-Za-z0-9]{36}' -e 'glpat-[A-Za-z0-9_-]{20}' \
  -e 'eyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}' \
  -e 'PuTTY-User-Key-File' > "$scratch/tokens"
split_tests "$scratch/tokens"
grep -E "$detectors" "$scratch/tokens.rest" > "$scratch/tokens.detectors" || true
report fail "secret-shaped tokens outside the tests" < <({ grep -v -E "$detectors" "$scratch/tokens.rest" || true; })
report warn "secret-shaped tokens in tests, samples and the masking code (fakes and patterns on purpose; read each)" < <(cat "$scratch/tokens.tests" "$scratch/tokens.detectors")
grep_tree -E -e '[A-Za-z][A-Za-z0-9+.-]*://[^/[:space:]:@"'"'"'<>]+:[^/[:space:]:@"'"'"'<>]{3,}@' > "$scratch/urlcreds"
split_tests "$scratch/urlcreds"
report warn "URLs with a user and password outside the tests (read each: placeholder or real?)" < "$scratch/urlcreds.rest"

# 4. Files that look like keys or secrets; agent files.
keyish='(\.p8|\.p12|\.pfx|\.pem|\.key|\.mobileprovision|\.provisionprofile|\.cer|\.keychain(-db)?|\.jks|\.keystore)$|(^|/)(\.env(\.[^/]*)?|id_rsa|id_dsa|id_ecdsa|id_ed25519|credentials(\.json)?|secrets?\.ya?ml|\.netrc|\.pgpass|kubeconfig|service-account[^/]*\.json)$'
grep -E -i "$keyish" "$scratch/kept" | grep -v -E '\.env\.example$' > "$scratch/keyish" || true
split_tests "$scratch/keyish"
report fail "files that look like keys or secrets" < "$scratch/keyish.rest"
report warn "key-like files in tests and samples (fakes on purpose; read each)" < "$scratch/keyish.tests"
report fail "agent files" < <({ grep -E '(^|/)(\.claude|\.codex|\.cursor|\.gemini|\.agents)/|(^|/)(CLAUDE|CLAUDE\.local|AGENTS|GEMINI)\.md$' "$scratch/kept" || true; })

# 5. Size.
g ls-tree -r -l "$tree" | awk '$4 != "-" { print $4 "\t" $5 }' > "$scratch/sizes"
# FILENAME, not NR == FNR: on a release tree the list of dropped files is empty, and NR == FNR would then hold for every
# line of the sizes, which would all count as dropped (and the size checks would see no file).
awk -F'\t' 'FILENAME == ARGV[1] { dropped[$0] = 1; next } !($2 in dropped)' "$scratch/dropped" "$scratch/sizes" > "$scratch/sizes.kept"
report fail "files over 50 MB" < <(awk -F'\t' '$1 > 52428800 { printf "%s (%d MB)\n", $2, $1 / 1048576 }' "$scratch/sizes.kept")
report warn "files over 5 MB" < <(awk -F'\t' '$1 > 5242880 && $1 <= 52428800 { printf "%s (%.1f MB)\n", $2, $1 / 1048576 }' "$scratch/sizes.kept")
total=$(awk -F'\t' '{ s += $1 } END { printf "%.0f", s / 1048576 }' "$scratch/sizes.kept")
echo "info the kept tree holds $total MB in $(wc -l < "$scratch/sizes.kept" | tr -d ' ') files"

# 6. Workspace notes and internal references.
report warn "workspace notes (internal decisions, the agents' folders)" < <(
  grep_tree -E -e 'halil-works' -e '\.claude/(jobs|projects)' -e '[Dd]ecisions?/[0-9]{4}' -e '(^|[^A-Za-z])[Dd]ecision [0-9]{4}' \
    -e 'jobs/[0-9a-f]{8}' -e 'journal/20[0-9]{2}/' -e 'personal/(mac-quicklook|dikiz)' -e 'knowledge/[a-z0-9-]+\.md' \
    | grep -v -x -F -e 'scripts/prepub-scan.sh' -e 'docs/publication.md' || true)
report warn "traces of how the work was split (lanes, the foundation, the plan's sections, the spike)" < <(
  grep_tree -E -e 'lane "[a-z0-9-]+"' -e 'lane:[a-z]' -e '[Ll]ane contract' -e '[Ff]oundation[- ](owned|owns)' -e 'plan §' \
    -e '\(M0[) #:]' -e 'M0 #[0-9]' -e '[Mm]orning list' | grep -v -x -F -e 'scripts/prepub-scan.sh' -e 'docs/publication.md' |
    grep -v -E '\.min\.js$' || true)

# 7. E-mail addresses that are not made up.
# (icon_16x16@2x.png is a file name, not an address)
examples='@([A-Za-z0-9-]+\.)*(example(\.(com|org|net))?|test|invalid|localhost|local)([^A-Za-z0-9.-]|$)|@[0-9]+x\.|^git@github\.com$|@mhtml\.blink|noreply|no-reply|users\.noreply\.github\.com'
grep_tree -E -e '[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}' > "$scratch/mails.all"
: > "$scratch/mails"
while IFS= read -r p; do
  [[ -n $p ]] || continue
  case $p in *LICENSE*|*LICENCE*|*COPYING*|*NOTICE*|*ThirdParty*|*.min.js|*/COpenEXR/*|*package-lock.json) continue ;; esac
  found=$(g show "$tree:$p" | grep -o -E '[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}' |
    grep -v -i -E "$examples" | grep -v -i -x -F -- "${public:-@@none@@}" || true)
  if [[ -n $found ]]; then echo "$p" >> "$scratch/mails"; fi
done < "$scratch/mails.all"
report warn "e-mail addresses that are not on an example domain (licence texts left out; read each)" < "$scratch/mails"

# 8. Kept files that point to a dropped file.
if (( ! release )) && [[ -s $scratch/dropped ]]; then
  pats=()
  while IFS= read -r d; do [[ -n $d ]] && pats+=(-e "${d%/}"); done <<< "$drops"
  report warn "kept files that name a dropped file (dangling after the cut; see docs/publication.md)" < <(
    grep_tree -F "${pats[@]}" | grep -v -x -F -e 'docs/publication.md' -e 'scripts/prepub-scan.sh' || true)
fi

echo "prepub-scan: $failures fail(s), $warnings warning(s)"
(( failures )) && exit 1
(( strict && warnings )) && exit 1
exit 0
