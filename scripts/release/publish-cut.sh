#!/bin/bash
# Prepares the public history of Dikiz: ONE commit, "Dikiz 1.0.0", with no parent, made from a reviewed tree and
# signed off with the owner's public identity (docs/ci.md, One-time setup, step 1). The local history carries the work
# e-mail address and internal notes and is never published. This script only writes a local branch and this
# repository's pre-push hook (scripts/release/pre-push-guard.sh: from then on a push of anything outside the public
# history, or of a commit or tag not made with the public address, is refused); it never pushes, never adds a remote and
# never changes another branch. The owner runs it, once, after reviewing the tree.
# Adapted from Zembil (docs/ci.md, One-time setup, step 1: the git commit-tree cut).
#
# Usage: scripts/release/publish-cut.sh --i-am-the-owner --identity-from DIR [options]
#   --i-am-the-owner     required: without it the script refuses to run (agents and CI never pass it)
#   --identity-from DIR  a repository whose own `git config --local user.name` and `user.email` are the public identity
#                        (the Zembil checkout; its global or system config never counts); or give --name and --email.
#                        Refused when the address is one the local history of this repository was written with
#   --name N, --email E  the public identity, given directly
#   --tree REF           the reviewed tree (default release/1.0.0); only what is committed there, nothing of the
#                        working folder
#   --branch NAME        the local branch to create (default public/main); refused if it exists and points elsewhere
#   --message TEXT       the commit message (default "Dikiz 1.0.0")
#   --accept-warnings    go on although the scan printed warnings (after reading them)
#   --dry-run            scan and print, create nothing
# The scan (before anything is written):
#   FAIL  the tree contains an author or committer e-mail of the local history other than the public one; the local
#         user's home path (/Users/<you>/); the agents' folders and scratch jobs under the home folder and the
#         workspace's name (paths of the working notes, not of the product); files that look like keys or secrets
#         (.p8, .p12, .pem, .key, .env*, .mobileprovision, id_rsa, id_ed25519) outside the tests' Fixtures/; anything
#         under .claude/
#   WARN  such files inside Packages/*/Tests/*/Fixtures/ (fakes on purpose), private-key blocks in files, files over
#         5 MB, internal notes (docs/lanes/, docs/status.md, docs/plan.json, docs/m0-report.md, docs/lane-contract.md,
#         docs/settings-window.md)
#   then  scripts/prepub-scan.sh --release (the open-repository scan: drop list, deny file, tokens, domains) when this
#         checkout has it, --strict unless --accept-warnings; a FAIL there stops the cut. Without it: a warning.
set -euo pipefail

usage() { sed -n '2,32p' "$0" | sed 's/^# \{0,1\}//'; }
owner=0 identityFrom="" name="" email="" tree=release/1.0.0 branch=public/main message="Dikiz 1.0.0" accept=0 dryRun=0
for arg in "$@"; do
  case $arg in
    -h|--help) usage; exit 0 ;;
    --i-am-the-owner) owner=1 ;;
  esac
done
if (( ! owner )); then
  echo "publish-cut: refused. This makes the public history of Dikiz; only the owner runs it, with --i-am-the-owner." >&2
  exit 2
fi
while (( $# )); do
  case $1 in
    --i-am-the-owner) shift ;;
    --identity-from) identityFrom=${2:?}; shift 2 ;;
    --name) name=${2:?}; shift 2 ;;
    --email) email=${2:?}; shift 2 ;;
    --tree) tree=${2:?}; shift 2 ;;
    --branch) branch=${2:?}; shift 2 ;;
    --message) message=${2:?}; shift 2 ;;
    --accept-warnings) accept=1; shift ;;
    --dry-run) dryRun=1; shift ;;
    *) echo "publish-cut: unknown option $1" >&2; exit 2 ;;
  esac
done
repo=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)
if [[ -n $identityFrom ]]; then
  # Only DIR's own .git/config: without --local, git falls back to the global identity (here the work address) and the
  # cut would be made with exactly the address it must keep out.
  [[ -d $identityFrom ]] || { echo "publish-cut: no folder $identityFrom" >&2; exit 2; }
  name=${name:-$(git -C "$identityFrom" config --local user.name || true)}
  email=${email:-$(git -C "$identityFrom" config --local user.email || true)}
  [[ -n $name && -n $email ]] ||
    { echo "publish-cut: $identityFrom has no user.name and user.email of its own (git config --local); give --name and --email" >&2; exit 2; }
fi
[[ -n $name && $email =~ ^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$ ]] ||
  { echo "publish-cut: no public identity (--identity-from DIR, or --name and --email with a plain address)" >&2; exit 2; }
treeID=$(git -C "$repo" rev-parse --verify --quiet "$tree^{tree}") || { echo "publish-cut: no tree $tree" >&2; exit 1; }
git check-ref-format "refs/heads/$branch" || { echo "publish-cut: not a branch name: $branch" >&2; exit 2; }

# The local (private) history: every ref but the public branch, refs that grow from the same public root commit (work
# made after the cut; what the pre-push guard lets through) and remote-tracking refs (after the first push these hold
# public commits, and commits GitHub made).
publicRoot=""
if publicHead=$(git -C "$repo" rev-parse --verify --quiet "refs/heads/$branch"); then
  publicRoot=$(git -C "$repo" rev-list --max-parents=0 "$publicHead")
fi
privateRefs=()
while IFS= read -r ref; do
  case $ref in "refs/heads/$branch"|refs/remotes/*) continue ;; esac
  if [[ -n $publicRoot && $(git -C "$repo" rev-list --max-parents=0 "$ref" 2>/dev/null || true) == "$publicRoot" ]]; then continue; fi
  privateRefs+=("$ref")
done < <(git -C "$repo" for-each-ref --format='%(refname)')
addresses=""
if (( ${#privateRefs[@]} )); then
  addresses=$(printf '%s\n' "${privateRefs[@]}" | git -C "$repo" log --stdin --format='%ae%n%ce' | sort -u)
fi
if [[ -n $addresses ]] && grep -q -i -x -F -e "$email" <<< "$addresses"; then
  echo "publish-cut: <$email> is an address the local history of this repository was written with: the private" >&2
  echo "   identity, not the public one (a global git config read through --identity-from?). Give the public address." >&2
  exit 2
fi

# The pre-push guard (scripts/release/pre-push-guard.sh) goes where git runs hooks for this repository (core.hooksPath
# included). Another pre-push hook is never overwritten: that is checked before anything is written.
guard="$repo/scripts/release/pre-push-guard.sh"
hook=$(git -C "$repo" rev-parse --path-format=absolute --git-path hooks/pre-push)
marker="Pre-push guard of Dikiz's repository"
[[ -f $guard ]] || { echo "publish-cut: no $guard" >&2; exit 1; }
if [[ -e $hook ]] && ! grep -q -F "$marker" "$hook"; then
  echo "publish-cut: $hook exists and is not this guard; merge scripts/release/pre-push-guard.sh into it by hand first" >&2
  exit 1
fi

echo "==> Public history of $repo"
echo "   tree      $tree ($treeID), $(git -C "$repo" ls-tree -r --name-only "$treeID" | wc -l | tr -d ' ') files"
echo "   identity  $name <$email>"
echo "   message   $message"
echo "   branch    $branch (local only)"

failures=0 warnings=0
fail() { echo "   FAIL $*" >&2; failures=$((failures + 1)); }
warn() { echo "   warn $*"; warnings=$((warnings + 1)); }
listed() { sed 's/^/          /' | head -20; }

files=$(git -C "$repo" ls-tree -r --name-only "$treeID")
# Every address the local history was written with (the public one is not among them: checked above).
others=$addresses
while IFS= read -r address; do
  [[ -n $address ]] || continue
  hits=$(git -C "$repo" grep -I -l -i -F -e "$address" "$treeID" -- 2>/dev/null | sed "s|^$treeID:||" || true)
  if [[ -n $hits ]]; then fail "a private address of the local history is in the tree:"; printf '%s\n' "$hits" | listed; fi
done <<< "$others"
home="/Users/$(id -un)/"
hits=$(git -C "$repo" grep -I -l -F -e "$home" "$treeID" -- 2>/dev/null | sed "s|^$treeID:||" || true)
if [[ -n $hits ]]; then fail "the tree names this Mac's home folder ($home):"; printf '%s\n' "$hits" | listed; fi
# Paths of the working notes, written with ~ or relative to the workspace: the agents' folders and their scratch jobs,
# and the workspace itself. The two scanners name these patterns on purpose and are left out.
# shellcheck disable=SC2088  # a pattern for the text "~/", not a path to expand
hits=$(git -C "$repo" grep -I -l -E -e '~/\.claude' -e '\.claude/[j]obs' -e 'halil[-]works' "$treeID" -- . \
  ':(exclude)scripts/release/publish-cut.sh' ':(exclude)scripts/prepub-scan.sh' 2>/dev/null | sed "s|^$treeID:||" || true)
if [[ -n $hits ]]; then fail "the tree names the agents' or the workspace's folders:"; printf '%s\n' "$hits" | listed; fi
keyish=$(printf '%s\n' "$files" | grep -E -i '(\.p8|\.p12|\.pem|\.key|\.mobileprovision|\.cer|\.keychain(-db)?)$|(^|/)(\.env(\..*)?|id_rsa|id_ed25519|credentials\.json|secrets?\.ya?ml)$' | grep -v '\.env\.example$' || true)
# The previewers' tests carry fake keys and profiles on purpose (Tests/<target>/Fixtures/): a warning, read each.
fixtures=$(printf '%s\n' "$keyish" | grep -E '^Packages/[^/]+/Tests/[^/]+/Fixtures/' || true)
hits=$(printf '%s\n' "$keyish" | grep -v -E '^Packages/[^/]+/Tests/[^/]+/Fixtures/' | grep . || true)
if [[ -n $hits ]]; then fail "files that look like keys or secrets:"; printf '%s\n' "$hits" | listed; fi
hits=$(printf '%s\n' "$files" | grep -E '(^|/)\.claude/' || true)
if [[ -n $hits ]]; then fail "agent files (.claude/):"; printf '%s\n' "$hits" | listed; fi

if [[ -n $fixtures ]]; then warn "key-like test fixtures (fakes on purpose; read each):"; printf '%s\n' "$fixtures" | listed; fi
hits=$(git -C "$repo" grep -I -l -E -e '-----BEGIN ([A-Z]+ )?PRIVATE KEY-----' "$treeID" -- 2>/dev/null | sed "s|^$treeID:||" || true)
if [[ -n $hits ]]; then warn "private-key blocks (fake ones in test fixtures are fine; read each):"; printf '%s\n' "$hits" | listed; fi
big=$(git -C "$repo" ls-tree -r -l "$treeID" | awk '$4 != "-" && $4 > 5242880 { print $5 " (" int($4 / 1048576) " MB)" }')
if [[ -n $big ]]; then warn "files over 5 MB:"; printf '%s\n' "$big" | listed; fi
hits=$(printf '%s\n' "$files" | grep -E '^docs/(lanes/|status\.md$|plan\.json$|m0-report\.md$|lane-contract\.md$|settings-window\.md$)' || true)
if [[ -n $hits ]]; then warn "internal notes ($(printf '%s\n' "$hits" | wc -l | tr -d ' ') files):"; printf '%s\n' "$hits" | listed; fi

# The open-repository scan of the documents' lane, on the same tree, as a release tree.
prepub="$repo/scripts/prepub-scan.sh"
if [[ -x $prepub ]]; then
  echo "==> scripts/prepub-scan.sh --release --tree $tree$( (( accept )) || echo " --strict")"
  strict=(--strict)
  if (( accept )); then strict=(); fi
  code=0
  "$prepub" --release --tree "$tree" --public-email "$email" ${strict[@]+"${strict[@]}"} || code=$?
  if (( code )); then fail "scripts/prepub-scan.sh refuses the tree (exit $code; above)"; fi
else
  warn "no scripts/prepub-scan.sh in this checkout: only this script's scan ran"
fi

if (( failures )); then
  echo "publish-cut: $failures problem(s) in $tree; fix the tree (a reviewed commit) and run again" >&2
  exit 1
fi
if (( warnings && ! accept )); then
  echo "publish-cut: $warnings warning(s); read them, then run again with --accept-warnings if the tree is right" >&2
  exit 1
fi
echo "   scan: no problem$( (( warnings )) && echo ", $warnings warning(s) accepted")"

if (( dryRun )); then
  echo "   (dry run) nothing created; the pre-push guard would go to $hook"
  exit 0
fi

# install_guard <root commit>: the hook, with the public address and the public root filled in.
install_guard() {
  local filled="$hook.publish-cut.$$"
  mkdir -p "$(dirname "$hook")"
  sed -e '/^# (template)/d' -e "s|@PUBLIC_EMAIL@|$email|g" -e "s|@PUBLIC_ROOT@|$1|g" "$guard" > "$filled"
  grep -q -F "public_root='$1'" "$filled" || { rm -f "$filled"; echo "publish-cut: the guard was not filled in" >&2; exit 1; }
  chmod 755 "$filled"
  mv -f "$filled" "$hook"
  echo "   pre-push guard: $hook (only commits that grow from $1 and carry <$email> are pushed)"
}

if existing=$(git -C "$repo" rev-parse --verify --quiet "refs/heads/$branch"); then
  if [[ $(git -C "$repo" rev-parse "$existing^{tree}") == "$treeID" && -z $(git -C "$repo" rev-list --max-count=1 --skip=1 "$existing") ]]; then
    echo "   $branch already holds that one commit ($existing); nothing to do but the guard"
    install_guard "$existing"
    exit 0
  fi
  echo "publish-cut: $branch exists and is something else; give another --branch" >&2
  exit 1
fi
first=$(GIT_AUTHOR_NAME="$name" GIT_AUTHOR_EMAIL="$email" GIT_COMMITTER_NAME="$name" GIT_COMMITTER_EMAIL="$email" \
  git -C "$repo" commit-tree "$treeID" -m "$message")
git -C "$repo" update-ref "refs/heads/$branch" "$first" ""
count=$(git -C "$repo" rev-list --count "$first")
shown=$(git -C "$repo" log -1 --format='%an <%ae> · %cn <%ce> · %s' "$first")
[[ $count == 1 && $(git -C "$repo" rev-parse "$first^{tree}") == "$treeID" && $shown == "$name <$email> · $name <$email> · $message" ]] ||
  { echo "publish-cut: the new commit is not what was asked for: $count commit(s), $shown" >&2; exit 1; }
echo "   $branch = $first: 1 commit, $shown"
install_guard "$first"
cat <<STEPS

Nothing was pushed. The owner's next steps (docs/ci.md, One-time setup, step 1):
  1. Create github.com/haliloncen/dikiz: public and empty (no README, licence or .gitignore from GitHub).
  2. This repository commits with the public identity from now on (its own .git/config):
       git -C "$repo" config user.name "$name"
       git -C "$repo" config user.email "$email"
  3. Push this one branch as main, and nothing else (never --all, --mirror or --tags; never an old branch). The
     pre-push guard refuses anything else, and any commit not made with <$email>; never --no-verify:
       git -C "$repo" remote add origin git@github.com:haliloncen/dikiz.git
       git -C "$repo" push -u origin "$branch:main"
       git -C "$repo" ls-remote origin      # refs/heads/main at $first and nothing else
  4. New work branches from origin/main. Bring changes from old branches over as a diff (git diff A B | git apply),
     never with cherry-pick: it keeps the old author address.
STEPS
