# Release checklist: the first release

The short list for Dikiz's first public release. The why and the exact commands are in `docs/ci.md` (the step numbers
below are its "One-time setup" steps). Tick in order; every step is the owner's.

## Before GitHub (local)

- [ ] The release tree is one commit (e.g. branch `release/1.0.0`) and carries: bundle id `works.halil.dikiz` (App Group
      `3XSUL2TZW6.works.halil.dikiz`), Sparkle 2 in the app with `SUFeedURL https://dikiz.halil.works/appcast.xml` and
      Dikiz's own `SUPublicEDKey`, the 20 languages, the site with `site/public/CNAME` = `dikiz.halil.works` and
      `product.version` in `site/src/config.mjs` = the version.
- [ ] `scripts/release/bundle-id.sh` prints `works.halil.dikiz`.
- [ ] `project.yml` pins Sparkle with `exactVersion: 2.11.0` (the version `scripts/release/sparkle-tools.sh` pins), and
      `ThirdPartyNotices.json` names Sparkle and Zembil (`verify-release.sh` fails a real release otherwise).
- [ ] `scripts/test.sh` and, on a quiet Mac, `scripts/test.sh --budgets` are green, the `ThisMac` tests included. They read this Mac's LaunchServices: an
      older Dikiz registered under another bundle id fails them on purpose, so remove it with `scripts/unregister.sh`
      and install a build with the release's id first.
- [ ] `docs/release-notes/<version>.md` exists (or the tag gets an annotated message).
- [ ] The local rehearsal passes on that tree (`docs/ci.md`, "Local rehearsal") and `verify-release.sh` shows no
      warning but the throwaway update key, and no note but `Unnotarized Developer ID` and the missing ticket.
- [ ] The tree is reviewed: no internal notes, no machine paths (`scripts/prepub-scan.sh --release`; read its warnings).

## GitHub

- [ ] Step 1: `publish-cut.sh --i-am-the-owner --identity-from <Zembil checkout> --tree release/<version>` (the
      identity comes from the Zembil repository's own `git config --local`; the cut also runs
      `scripts/prepub-scan.sh --release` and installs the pre-push guard). Check `git config --local user.email` of the
      Zembil checkout is the public address first. Create the empty public repository `haliloncen/dikiz`, set the
      public identity in this repository (`git config user.name` / `user.email`, as printed), push `public/main` as
      `main` (nothing else; never `--no-verify`: the guard refuses old branches and commits with the work address).
- [ ] Step 2: repository settings: Actions (GitHub actions only, SHA pinning required, fork approval, read-only token)
      and private vulnerability reporting on (the Security tab shows "Report a vulnerability").
- [ ] Step 3: Pages source GitHub Actions → Cloudflare DNS `CNAME dikiz → haliloncen.github.io.`, proxy status
      **DNS only** (grey cloud) → wait until `dig +short CNAME dikiz.halil.works` prints `haliloncen.github.io.` →
      **then** the custom domain `dikiz.halil.works` → Enforce HTTPS when offered. Re-run the Website workflow.
- [ ] Step 4: environments `release` (reviewer: owner, tags `v*`) and `release-dry-run`, before any secret.
- [ ] Steps 5–8: secrets in the `release` environment: Developer ID .p12 + password, notary key + id + issuer (Zembil's
      team key), `SPARKLE_ED_PRIVATE_KEY` (only after the check of step 7 says "same key"; back the key up in the
      password manager), `HOMEBREW_TAP_DEPLOY_KEY` (new deploy key on `haliloncen/homebrew-tap`).
- [ ] Step 9: rulesets for `v*` tags and `main` (after CI has run once, so its checks can be required).
- [ ] CI is green on `main` **before the tag** (first hosted run: read the Runner facts step if a test fails; keep
      about 30 minutes for one round of fixes; never loosen or skip a test to get there).

## Release

- [ ] Step 10: a dry run (Actions → Release → `<version>`, dry run ✓); look at the artifact.
- [ ] `git tag -a v<version> -m "Dikiz <version>" origin/main && git push origin v<version>`.
- [ ] Approve `build` → wait for notarization → (look at the artifact) → approve `publish`. Never upload the files of a
      local rehearsal by hand: the real release comes only from `release.yml`.
- [ ] `check` is green: https://dikiz.halil.works/appcast.xml shows the version, the tap has `dikiz <version>`.
- [ ] On a clean account: `brew install --cask haliloncen/tap/dikiz`, open Dikiz, a Quick Look preview works,
      Gatekeeper says nothing.
- [ ] The video and the site's links point at the release.
