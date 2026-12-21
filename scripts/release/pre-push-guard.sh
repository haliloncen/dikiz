#!/bin/bash
# (template) scripts/release/publish-cut.sh installs this file as the repository's pre-push hook, with the public
# (template) address and the public root commit filled in. As it stands here (not filled in) it refuses every push.
# Pre-push guard of Dikiz's repository (docs/ci.md, One-time setup, step 1), installed by scripts/release/publish-cut.sh.
# The local history of this repository carries a private address and internal notes; the public history begins with
# one commit, made with the public identity. This hook refuses a push that would send
#   - a commit outside the public history: its root is not the public root commit (an old local branch, a cherry-pick
#     onto one, a merge of the two histories);
#   - a commit whose author or committer address is not the public one (made before `git config user.email`, or with
#     the global identity);
#   - an annotated tag whose tagger address is not the public one.
# Commits the remote already has are not checked again (a merge made on GitHub carries GitHub's address). Deleting a
# remote branch sends nothing and passes. `git push --no-verify` skips every hook: never use it in this repository.
set -euo pipefail

public_email='@PUBLIC_EMAIL@'
public_root='@PUBLIC_ROOT@'
remote=${1:-}

say() { echo "pre-push (public history guard): $*" >&2; }
lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }
if ! [[ $public_email =~ ^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$ && $public_root =~ ^[0-9a-f]{40}([0-9a-f]{24})?$ ]]; then
  say "this guard was never filled in (scripts/release/publish-cut.sh installs it); every push is refused"
  exit 1
fi
want=$(lower "$public_email")

problems=0
refuse() { say "$*"; problems=$((problems + 1)); }
# Every line: <local ref> <local object> <remote ref> <remote object> (githooks(5), pre-push).
while read -r local_ref local_object _remote_ref _remote_object; do
  [[ -n ${local_ref:-} ]] || continue
  if [[ $local_object =~ ^0+$ ]]; then continue; fi
  if [[ $(git cat-file -t "$local_object") == tag ]]; then
    tagger=$(git cat-file tag "$local_object" | sed -n 's/^tagger .*<\([^>]*\)>.*/\1/p' | head -1)
    if [[ $(lower "$tagger") != "$want" ]]; then refuse "$local_ref: tagged by <$tagger>, not by the public address"; fi
  fi
  roots=$(git rev-list --max-parents=0 "$local_object")
  if [[ $roots != "$public_root" ]]; then
    refuse "$local_ref is not in the public history (it does not grow from the public commit ${public_root:0:12}): an old local branch?"
    continue
  fi
  # The commits this push sends: not on the remote's branches yet (with a URL instead of a remote name, all of them).
  not=()
  if [[ -n $remote && $remote != *[/:]* ]]; then not=(--not --remotes="$remote"); fi
  while read -r commit author committer; do
    [[ -n ${commit:-} ]] || continue
    if [[ $(lower "$author") != "$want" || $(lower "$committer") != "$want" ]]; then
      refuse "$local_ref: commit ${commit:0:12} is by <$author>, committed by <$committer>; only the public address is pushed"
    fi
  done < <(git log --format='%H %ae %ce' "$local_object" ${not[@]+"${not[@]}"})
done

if (( problems )); then
  say "$problems problem(s); nothing was pushed. Set the public identity (git config user.name / user.email in this"
  say "repository), make the commits again from origin/main, and bring old work over as a diff (docs/ci.md, step 1)."
  exit 1
fi
exit 0
