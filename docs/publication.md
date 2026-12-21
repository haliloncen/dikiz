# Publication: from the local repository to the public one

The public repository `haliloncen/dikiz` starts with **one commit**, "Dikiz 1.0.0", made with the owner's public identity
from a reviewed release tree. The local history is never published: it was written with another address and carries
working notes. This page says which files the release tree leaves out, how the tree is checked, and in what order. The
cut itself (`git commit-tree`, the push, the GitHub settings) is in the release book, `docs/ci.md`, "One-time setup",
step 1, and its script `scripts/release/publish-cut.sh`.

Nothing here deletes a file from the working branches: the drop list is applied only on the release branch.

## The drop list

These paths are internal working notes: the plan, the contracts and status reports of the parallel lanes that built
Dikiz, measurements on one Mac with times and machine paths, and porting instructions for agents. They are not part of
the public tree. `scripts/prepub-scan.sh` reads the list between the markers below; keep one path per line (a folder ends
with `/`).

<!-- drop-list:start -->
```text
docs/lanes/
docs/lane-contract.md
docs/plan.json
docs/status.md
docs/m0-report.md
docs/settings-window.md
```
<!-- drop-list:end -->

| Path | What it is | Why it stays local |
|---|---|---|
| `docs/lanes/` | one brief per lane (app, archive, code, data, diagram-folder, markdown, media, package, plain, print3d) | agent briefs: ownership, scratch folders, the order of work |
| `docs/lane-contract.md` | how the lanes share the repository | internal process; ownership comments in `Catalog/*.yaml`, `Extensions/*/target.yml` and `Package.swift` point to it |
| `docs/plan.json` | the plan, its decisions and the type matrix (Turkish) | internal plan; the site's type list comes from `Catalog/*.yaml` |
| `docs/status.md` | the night's status report per plan row | internal report |
| `docs/m0-report.md` | the spike measurements of 2026-12-19 | times and paths of one Mac; the findings that matter are in `docs/architecture.md` and the code comments |
| `docs/settings-window.md` | the porting contract of the Zembil settings window | agent instructions with machine paths and scratch folders; the window's rules live in its code and tests |

Also never public (the scan fails on them): anything under `.claude/` (agent worktrees and settings; git-ignored), agent
instruction files (`CLAUDE.md`, `AGENTS.md`), keys, certificates, provisioning profiles and `.env` files outside the
tests' `Fixtures/`, and the local history itself (`archive/*` branches).

## What stays, and what to know about it

- `docs/architecture.md` stays: it is the public design overview. On the release branch its first paragraph no longer
  names the plan, the lane contract or the spike report.
- **Comments** that cited a dropped file (`Catalog/*.yaml`, `Extensions/*/target.yml`, `Package.swift`, the
  entitlements, Swift comments, the site's editor comments) were reworded on the release branch: they keep the rule and
  drop the pointer. The working branches keep the pointers; `scripts/prepub-scan.sh` lists them as warnings there.
- `site/scripts/types.mjs` (`npm run types`) makes `site/src/data/types.json` from the app's own catalog
  (`Catalog/*.yaml`), so the site's type tables follow the app; `site/tests/source.test.mjs` checks that the two agree.
- The site's docs carry editor comments (`<!-- for editors only … -->`) that say what each page rests on; they are never
  shown on a page.
- Test fixtures hold made-up secrets, keys, profiles and paths on purpose (`Packages/DikizKit/Tests/*/Fixtures/`): they
  test the masking. The scan lists them as warnings to read, never as failures.
- `docs/images/samples/` holds the made-up files the README's pictures are drawn from (`scripts/readme-images.sh`),
  including a `.env` file with fake values.

## Checking a tree

```sh
scripts/prepub-scan.sh --public-email <the public address>                 # this branch, as the cut will leave it
scripts/prepub-scan.sh --tree release/1.0.0 --release --public-email <…>   # the release tree itself
```

It prints paths, never the matched text. **FAIL** (exit 1): an address of the local history other than the public one
(or its company domain), any fixed string in the local deny file `.git/prepub-deny` (one per line, never committed),
this Mac's home folder, secret-shaped tokens outside the tests, key-like files outside `Fixtures/`, agent files, files
over 50 MB, and with `--release` any file of the drop list. **Warnings** (exit 0; `--strict` makes them fail): fakes in
tests, other `/Users/<name>/` paths, workspace notes, e-mail addresses that are not on an example domain, files over 5 MB,
and kept files that name a dropped file. Read every warning once before the cut.

## Order

1. The work branches merged; the gates green (`docs/ci.md`).
2. `scripts/prepub-scan.sh --public-email <…>` on the integration branch: 0 FAIL; every warning read.
3. Make the release branch from it: `git switch -c release/1.0.0`, `git rm -r` the drop list (the paths above), commit;
   then the `docs/architecture.md` paragraph and the comments that pointed to the dropped files, commit.
4. `scripts/prepub-scan.sh --tree release/1.0.0 --release --public-email <…>`: 0 FAIL.
5. The owner runs `scripts/release/publish-cut.sh` (its own scan runs again) and the rest of `docs/ci.md`, step 1.
