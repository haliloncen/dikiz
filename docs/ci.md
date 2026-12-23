# CI/CD: the release book

How Dikiz is built, tested and released on GitHub: three workflows in `.github/workflows/`, the release scripts in
`scripts/release/`, the packaging in `packaging/`, and the one-time setup the owner does by hand when the repository is
created. What can be checked without GitHub is checked locally before each release ("Local rehearsal" at the end). The
pipeline is Zembil 1.0.0's, adapted; the scripts say so in their headers.

Distribution: a notarized DMG on GitHub Releases, the Homebrew cask `haliloncen/tap/dikiz`, and in-app updates through
Sparkle 2 from `https://dikiz.halil.works/appcast.xml`. macOS 26 or later, Apple silicon only. Licence: Apache 2.0, the
code ported from Zembil included (`LICENSE`, `NOTICE`, `LICENSES/Apache-2.0.txt`).
The short list for the first release: `docs/release-checklist.md`.

## Overview

```
pull request / push to main ──► ci.yml
    swift   (macOS, xcode-27, three machines at once)
              tests 1/2, 2/2   runner facts, swift build --build-tests, scripts/test.sh --part 1/2 and 2/2
              app              XcodeGen (pinned), gen-catalog --check, l10n-scan --check, Python/Swift scripts compile,
                               the app (Release, ad hoc, signed inside out), release.sh --dry-run →
                               verify-release.sh --dry-run, every other script's dry run
    site    (ubuntu)           npm ci, check:i18n, build, npm test
    lint    (ubuntu)           actionlint (+ shellcheck on every run block), shellcheck scripts/release/*.sh, py_compile

tag v1.0.0 (on a commit of main) ──► release.yml
    prepare  (ubuntu)  version from the tag, "is it on main", bundle id = works.halil.dikiz, release notes
    build    (macOS)   ◆ approval 1, environment "release": the signing secrets
                       secrets set? (checked, nothing written) → Sparkle's tools (pinned) → published appcast →
                       build-app.sh (clean Release, ad hoc, no key anywhere yet) → keychain.sh setup → key files →
                       release.sh --app: sign-app.sh with the
                       Developer ID SHA-1 (inside out, hardened runtime, entitlements) → notarize + staple the app →
                       make-dmg.sh (signed) → notarize + staple the DMG → EdDSA signature of the DMG, checked against
                       the app's SUPublicEDKey → appcast.xml (this release on top of the published one) → dikiz.rb
                       → verify-release.sh → brew audit --cask --strict + brew style (throwaway tap, brew trust)
                       → artifact dikiz-1.0.0 → keys and keychain removed
    publish  (ubuntu)  ◆ approval 2, environment "release": public from here on
                       provenance attestation → GitHub release v1.0.0 (DMG, appcast.xml, SHA256SUMS.txt), marked Latest
                       → gh workflow run pages.yml → Casks/dikiz.rb committed to haliloncen/homebrew-tap (deploy key)
    check    (ubuntu)  https://dikiz.halil.works/appcast.xml and the tap show 1.0.0

Run workflow (Actions → Release), dry run ✓ ──► release.yml: same build and checks, ad hoc, a throwaway update key,
                                                 nothing sent to Apple, nothing published; the result is the artifact

push to main touching site/ · release.yml · by hand ──► pages.yml
    build   CNAME check, npm ci, check:i18n, build, npm test, + appcast.xml of the Latest release → site/dist/appcast.xml
    deploy  GitHub Pages (environment github-pages) → https://dikiz.halil.works
```

Only GitHub's own `actions/*` are used, each pinned to a full commit SHA (the same pins as Zembil's).

## The workflows

### ci.yml

Triggers: pull requests to `main`, pushes to `main`, by hand. `permissions: {}`, each job `contents: read`; no secrets,
so fork pull requests run it unchanged. A newer push to a pull request cancels the older run; runs on `main` finish.

`swift-parts` (`runs-on: xcode-27`, fixed in the file, 45 minutes): three machines at once, two for the tests and one for
the app (steps 2, 5, 8, 9 and 10; the generated `Info.plist`s of step 5 on all three). `swift`, on ubuntu, passes when all
three did; it carries the name the branch rules ask for, "Swift package and app".

1. **Toolchain**: `xcodebuild -version`, `swift --version`, and the macOS SDK version: below 26 the job fails at once
   with a message that names `XCODE_DEVELOPER_DIR`. `DEVELOPER_DIR` comes from that variable, default
   `/Applications/Xcode_27.0.app/Contents/Developer` (the owner's Xcode 27.0, 27A266a).
2. **XcodeGen 2.49.1**: the release zip, SHA-256 checked (`scripts/gen-project.sh` needs it; the image has none).
3. **Runner facts**: macOS version, CPUs, memory, screens (size, scale, notch), scroller style, Reduce Motion /
   Reduce Transparency / Increase Contrast, appearance, how many Quick Look extensions pluginkit knows. Printed for the
   record, never fails (`continue-on-error`). Zembil's first hosted run failed on exactly these facts.
4. SwiftPM cache (downloads only, keyed on `Packages/DikizKit/Package.resolved`).
5. `scripts/gen-catalog --check`: the generated type catalog matches `Catalog/`; then `scripts/gen-catalog` writes the
   appexes' `Generated/Info` (git-ignored; the tests read it), and `scripts/l10n-scan.py --check`: no user-visible
   literal outside the string tables.
6. `swift build --build-tests --force-resolved-versions` in `Packages/DikizKit`.
7. **Tests**: `scripts/test.sh --no-build --part 1/2` and `2/2`: every test target but the time budgets; see "Which Swift
   tests run". Then, on the first machine, `dikiz-host-tool strings --check` and `notices --check`: the committed English
   strings and third-party notices match their sources.
8. `python3 -m py_compile scripts/release/appcast.py`; `swiftc -typecheck` on `scripts/release/*.swift` and
   `packaging/dmg/background.swift`.
9. **The app**: `build-app.sh` (Release, the version of `Config/Base.xcconfig`, a fresh build number, signed ad hoc),
   then `sign-app.sh <app> -` signs it again inside out and checks every piece.
10. **Release scripts, dry runs**: `release.sh <version> --dry-run --app …` with a throwaway EdDSA key from
    `test-ed-key.swift` (the DMG, the update signature, the appcast, the cask), `verify-release.sh --dry-run` on the
    result, and the `--dry-run` of `notarize.sh`, `keychain.sh setup|cleanup`, `release-notes.sh`, `fetch-appcast.sh`,
    `sparkle-tools.sh`; `publish-cut.sh` must refuse without `--i-am-the-owner` (exit 2).

`site` (ubuntu): `npm ci`, `npm run check:i18n` (the 20 languages), `npm run build` (astro build and the size report),
`npm test` (the layout tests need Chromium and skip themselves on this runner).

`lint` (ubuntu): the open-repository scan `scripts/prepub-scan.sh --release` (docs/publication.md; the public address is
the author of the history's first commit, "Dikiz 1.0.0"; a FAIL fails the job, warnings are printed), actionlint 1.7.12
(checksum-pinned download; it runs shellcheck on every `run:` block), `shellcheck scripts/release/*.sh
scripts/prepub-scan.sh`, `py_compile`.

#### How long it takes

Until 2026-12-23 one machine did everything one after the other: 33 minutes, 28 of them the tests. Half of that was the
settings window in 20 languages (`DikizHostTests`), whose tests wait for each other because they need the main thread.
Now `scripts/test.sh` starts every test target as a process of its own, one per CPU at a time, with the long suites
(`DikizHostTests.DiagnosticsSectionTests`, `MediaKitTests.RobustnessTests`, …) on their own, and two machines share them.
On an M3 Max all tests take 90 s, before 11 to 16 minutes; on GitHub the first parallel run took 13 minutes in all. The
seconds in the script only set the order and the two halves: a suite that grew long gets a line there.

Each process has a temporary folder of its own (`TMPDIR`), because some tests look at what they leave there. A process that
runs no test fails, so a renamed suite cannot drop out unseen.

Many tests have a time limit against runaway input (mostly 1 to 5 s). It means a machine that does nothing else, and three
processes on three virtual CPUs slow each other down: in the first parallel run four of these tests took 1.07 to 2.32 s
instead of 1 or 2. So a test that failed only its time limit (`XCTAssertLessThan`) runs again when the others are done, by
itself and with the same limit, as every test did before; GitHub shows a warning with its name. Any other failure stays one.

Try a change here before it goes to GitHub: `scripts/test.sh` runs the same tests. `--slow` puts them on the efficiency
cores, about four times slower than GitHub's machine; time limits fail there, any other failure is real.

#### Which Swift tests run

All of them but the time budgets below, with nothing to list when a target or a suite is added. The suites that read the
owner's corpora or write pictures (`DIKIZ_DIAGRAM_CORPUS`, `DIKIZ_P3D_CORPUS`, `DIKIZ_DUMP`, `DIKIZ_PERF`, `DIKIZ_SHOTS`)
skip themselves unless their variable is set; CI sets none.

Tests that may behave differently on the hosted runner (never loosen them, fix them or leave them out in
`scripts/test.sh` with the reason next to it, in a reviewed pull request):

- the live `pluginkit` scan of the inventory (a 5 s budget) and the performance budgets (3 CPUs instead of 16);
- the chrome's look reads Reduce Transparency and Increase Contrast from NSWorkspace, and the runner has Reduce
  Transparency on;
- `DikizHostTests` draw windows offscreen (`dikiz-host-tool shot`); the runner's screen is 1024×768 at 1x.

The first hosted run (2026-12-21, `main` 7db6498) failed 21 of the XCTest cases; the 128 Swift Testing tests and the
this-Mac tests passed. Two causes:

- **Goldens, "image size differs from golden"** (RenderKit, PlainKit, Print3D, PackageKit, MediaKit, Highlight):
  `Offscreen.png` took the bitmap from `bitmapImageRepForCachingDisplay(in:)`, which for a view without a window uses
  the main screen's backing scale: 2 on a Retina Mac, 1 on the runner. Fixed in the code, not in the goldens:
  `Offscreen` draws at a fixed 2x (`Offscreen.defaultScale`), whatever the screens are.
- **Time budgets on 3 shared virtual CPUs**, now left out by `scripts/test.sh`, unchanged and a local gate: every suite named `*PerfTests` or `*PerformanceTests`, plus `TextMaskingTests/testEndlessLines`,
  `HighlightTests/testTextThumbnailWarmBudget` and `FolderViewTests/testLargeFolderPerformance` (49 of 1207 tests).
  Measured on the runner: `PlainPerfTests` 71 and 191 ms against 50 and 150, `HighlightTests.PerfTests` 164 and
  182 ms against 150, `DataKitTests.PerformanceTests` 242 ms against 150 on one run and green on two others,
  `testEndlessLines` 1.02 and 1.14 s against 1 s. What a shared VM measures depends on its neighbours, so a budget
  there either fails at random or has to be loosened; neither is a gate. The guards against runaway input
  (`…IsFast`, `…Quickly`, the bombs) have limits of seconds and run on the runner. Run the skipped ones before a
  release, with nothing else going on: `scripts/test.sh --budgets`.

The window tests no longer read the machine: the settings models ask no `pluginkit` (`ExtensionInventory.noneInstalled`),
the type predictions use a fixed type tree, the accent is `007AFF` and Increase Contrast and Reduce Transparency are off
in every test window and shot, and the window tests take one turn at a time (`WindowTurn`), so no window shows another
test's language. `ShotToolTests` passes on the owner's Mac since that change (it failed there before, 2026-12-20).

The **this-Mac tests**, whose names end in `ThisMac` (`CatalogToolTests.testCatalogMatchesThisMac`,
`testThumbnailClaimsCarryNoForbiddenExtensionOnThisMac`, `InventoryTests.testLiveScanOfThisMac`,
`DiagnosticsReportTests.testLiveAnswersForCommonTypesOnThisMac`, `testLiveCatalogReportAndBudgetOnThisMac`), read this
Mac's `pluginkit` and LaunchServices type database (macOS's declarations and every installed app's) by design, and an
old Dikiz registered under another bundle id makes them fail on purpose. On the runner they may fail for the runner's
own reasons: if they do, the owner decides in a reviewed pull request whether `scripts/test.sh` leaves them out there, with
that reason next to it; they are never loosened. So: run CI on GitHub once before the first tag, and keep about 30
minutes for one round of fixes.

### release.yml

Triggers: a pushed tag `v1.2` or `v1.2.3`; by hand (Actions → Release → Run workflow) with a version and the dry-run box,
ticked by default. `permissions: {}`. Concurrency: real releases one at a time (each adds to the appcast the previous
one published), never cancelled; dry runs side by side.

`prepare` (ubuntu, `contents: read`): the version must look like `1.0.0`; a real release must run on its own tag, and the
tag's commit must be on `main`; `scripts/release/bundle-id.sh` (the id the sources declare) must equal `BUNDLE_ID`
(default `works.halil.dikiz`), dry runs included; `release-notes.sh` finds the notes (`docs/release-notes/<v>.md`, else
the annotated tag's message, else an error; dry runs get a placeholder) and uploads them as an artifact.

`build` (macOS, `RELEASE_MACOS_RUNNER` or `xcode-27`, 150 minutes, environment `release` for a real run and
`release-dry-run` for a dry run, `contents: read`):

1. Real run: every secret of the release is checked for being set (the .p12 and its password, notary key, key id,
   issuer, Sparkle key, tap deploy key), **before** anything else and without writing any of them.
2. Toolchain (the Xcode folder exists, SDK ≥ 26), XcodeGen 2.49.1 (pinned), Sparkle's tools (`sparkle-tools.sh`:
   Sparkle 2.11.0's `sign_update`, SHA-256 pinned; assigned first, so that a checksum mismatch fails the step).
3. `fetch-appcast.sh`: the appcast of the Latest release (none before the first release).
4. **The app**: `build-app.sh` (a clean Release build, signed ad hoc, `MARKETING_VERSION` = the tag's version,
   `CURRENT_PROJECT_VERSION` = `build-number.sh`, UTC `YYYYMMDDHHMM`, higher than the appcast's newest). Nothing secret
   exists yet: no key file on disk, no signing keychain in the search list, no notary id or issuer in the environment
   while Xcode and the SwiftPM packages build.
5. Real run: `keychain.sh setup` (a throwaway keychain from `DEVELOPER_ID_P12_BASE64` / `_PASSWORD`; outputs the
   identity's SHA-1), then the notary and Sparkle key files, written with `umask 077` to `$RUNNER_TEMP/keys`.
   Dry run: a throwaway EdDSA key (`test-ed-key.swift`), no keychain.
6. `release.sh <version> --app <the app of step 4>`: `sign-app.sh` with the certificate's SHA-1 (inside out, see
   "Signing"), the checks (version, build above the appcast's newest, bundle id, Sparkle feed and key),
   `notarize.sh` + staple for the app, `make-dmg.sh` (Finder layout on the runner, signed), `notarize.sh` + staple for
   the DMG, `sign_update` on the stapled DMG (the key file, never the command line) and `ed25519-verify.swift` against
   the app's `SUPublicEDKey`, `appcast.py add`, `write-cask.sh fill`.
7. `verify-release.sh` checks the folder again from scratch and writes `SHA256SUMS.txt`.
8. `brew audit --cask --strict` and `brew style` (RuboCop with Homebrew's rules, as a tap's CI runs it) in a throwaway
   local tap, with `HOMEBREW_DEVELOPER=1` (deprecations are errors) and `brew trust --cask` (Homebrew 6+ loads nothing
   from an untrusted tap); untrusted and untapped afterwards.
9. The artifact `dikiz-<v>` (DMG, appcast.xml, dikiz.rb, SHA256SUMS.txt, the notes) — 30 days; dry runs 7.
10. `always()`: the key files and the keychain are removed.

`publish` (ubuntu, environment `release` again: the second approval; `contents: write`, `actions: write`,
`id-token: write`, `attestations: write`): `sha256sum -c` on the artifact, a build provenance attestation for the DMG,
the GitHub release (created as a draft, files uploaded, then published `--latest`; a re-run with the same files passes,
a published release with other files is never changed), `gh workflow run pages.yml`, then the tap: checkout of
`haliloncen/homebrew-tap` with the deploy key, `write-cask.sh tap` writes `Casks/dikiz.rb` and commits it as
`github-actions[bot]`, pushed only when it changed.

`check` (ubuntu): the website's `/appcast.xml` shows the new version (30 tries, 30 s apart), and the tap's
`Casks/dikiz.rb` has it.

### pages.yml

Triggers: a push to `main` touching `site/**`, the workflow or `fetch-appcast.sh`; by hand (with an optional `reason`;
`release.yml` names the release). `concurrency: pages`, never cancelled.

`build` (`contents: read`, `pages: read`): fails without `site/package.json`; **custom domain**: `site/public/CNAME` (a
file of the site) must say `dikiz.halil.works` when it exists (a warning when it does not); `npm ci`, `check:i18n`,
`build`, `npm test`; fails if the build brought its own `appcast.xml`; then `fetch-appcast.sh --out
site/dist/appcast.xml`, `configure-pages`, `upload-pages-artifact`. `deploy` (`pages: write`, `id-token: write`,
environment `github-pages`): `deploy-pages`.

With an Actions deployment GitHub takes the custom domain from the repository's Pages settings, not from the CNAME
file; the file keeps the domain written down in the tree, and the check keeps the two in agreement.

### Where the appcast lives

The app's release channel reads `SUFeedURL https://dikiz.halil.works/appcast.xml`. The feed is **never committed**: each
GitHub release carries its own `appcast.xml` (that release on top of the ten before it), and `pages.yml` fetches the
one of the release GitHub marks **Latest** on every site build. So a release needs no commit to `main`, a site change
never drops the feed, and rolling back is choosing which release is Latest. `fetch-appcast.sh` refuses a file that is
not a Sparkle appcast or whose newest item has no EdDSA signature. Before the first release `/appcast.xml` answers 404.

The update is the DMG itself (the same notarized, stapled file people download); Sparkle 2 mounts it and installs the
app from it. Its EdDSA signature is made after stapling, so the signed bytes are the published bytes.

### Homebrew tap: direct commit

`publish` commits `Casks/dikiz.rb` straight to the tap's default branch through a deploy key that reaches that
repository alone. A pull request would add a third click and a window in which the release is out but `brew install`
still gives the old version, for the same write access. Switch to a pull request if the tap ever gets other
maintainers.

The cask (`packaging/homebrew/dikiz.rb`, filled by `write-cask.sh fill` from the built app): `auto_updates true`
(Sparkle updates it; `brew upgrade` leaves it alone), `depends_on arch: :arm64`, `depends_on macos: :tahoe` (from the
app's `LSMinimumSystemVersion` 26.0 via `appcast.py brew-macos`; the bare symbol means "this or newer": the string form
`">= :tahoe"` is deprecated and fails `brew audit` in developer mode), `livecheck` from the appcast, and `zap` for the
preferences, caches, HTTP storage, saved state, the extensions' containers and Application Scripts
(`works.halil.dikiz.*`), and the App Group's container and its own Application Scripts folder (macOS makes one for the
team-prefixed group too: `~/Library/Application Scripts/3XSUL2TZW6.works.halil.dikiz`). The bundle id and the group are
read from the signed app, never written by hand; `verify-release.sh` checks both App Group lines.

## Signing

`sign-app.sh <app> <identity>` signs **inside out** and never with `--deep`: every extension's own frameworks, every
`.appex` with `Extensions/<Name>/<Name>.entitlements` (sandbox, the App Group; JIT for Code and Diagram; network client
for Markdown, Diagram and Media), Sparkle's `Autoupdate`, `Updater.app`, `Sparkle.framework`, any other framework or
dylib, and last the app with `App/Dikiz.entitlements`. Sparkle's XPC services (`Installer.xpc`, `Downloader.xpc`) are
for sandboxed apps only: Sparkle's [Sandboxing](https://sparkle-project.org/documentation/sandboxing/) page says "The
Installer XPC Service is required for Sandboxed applications" and "If you do not sandbox your application and thus do
not enable Sparkle's XPC Services ... you may choose to remove these services". The app is not sandboxed (its extensions
are) and its `Info.plist` enables neither service (`SUEnableInstallerLauncherService`, `SUEnableDownloaderService`), so
`sign-app.sh` removes `Sparkle.framework/Versions/B/XPCServices` before signing, and `verify-release.sh` fails if it is
there. (A sandboxed app would keep them, `Downloader.xpc` with its own entitlements.)

Sparkle is one release everywhere: `sparkle-tools.sh` pins the tools that sign the update (2.11.0, by SHA-256), and
`project.yml` pins the framework the app embeds to the same release (`exactVersion: 2.11.0`, never `from:`): the
Xcode project's `Package.resolved` is not in git, so `from:` would let a newer Sparkle into a release unseen.
`verify-release.sh` fails when the embedded framework's version is not the pinned one, and, in a real release, when
the app's `ThirdPartyNotices.json` is missing or lacks Sparkle (when embedded) or Zembil (Apache-2.0). Every piece gets `--options runtime` and a secure timestamp (none for ad hoc). It refuses an
entitlements file with an unexpanded `$(…)`, clears extended attributes first, and then checks each piece: the same
certificate (by SHA-1), the runtime flag, the entitlements, and `codesign --verify --strict --deep` on the whole.

The identity is the certificate's **SHA-1**, never its name: codesign reads a name in its arguments as Mac Roman unless
the user's text encoding is UTF-8, which the runner's is not, so "Ö" in "Halil Öncen" matches nothing (Zembil's first
real run failed on that). `keychain.sh` and `release.sh --identity` resolve the name to the SHA-1.

Xcode builds ad hoc in CI and in `release.sh` (`build-app.sh` passes `CODE_SIGN_IDENTITY=-`); only `sign-app.sh` uses
Developer ID, so a missing provisioning profile or a keychain prompt cannot stop the build half way.

## Runner

GitHub's hosted `xcode-27` image: macOS 27, Apple silicon (M1, 3 CPUs, 7 GB), Xcode 27.0 (27A266a, the owner's build)
at `/Applications/Xcode_27.0.app`, 27.1 as the default; free and unlimited for public repositories, a fresh VM per job.
Dikiz needs the macOS 26 SDK or later (deployment target 26.0, arm64 only), so any image with Xcode 26 or later would
build it; the SDK check fails the job on anything older. Facts of the image that tests meet (Zembil, 2026-12-19): a
1024×768 1x screen without a notch, Reduce Motion and Reduce Transparency on, legacy scrollers in test processes.

- `ci.yml`'s `runs-on: xcode-27` is fixed in the file: it runs pull-request code and must never reach a self-hosted
  machine. A larger hosted image (`xcode-27-xlarge`) is a reviewed change of that line.
- `RELEASE_MACOS_RUNNER` (repository variable) is the `runs-on` of `release.yml`'s build alone (default `xcode-27`).
- `XCODE_DEVELOPER_DIR` picks the Xcode for both; `RELEASE_XCODE_DEVELOPER_DIR` overrides it for the release build.
  When the image drops 27.0, set it to the 27.x in use; the Toolchain step says so.
- `.github/actionlint.yaml` lists `xcode-27` and `xcode-27-xlarge`, which actionlint 1.7.12 does not know yet.

## Secrets and variables

Secrets live in the **`release` environment** only: a job sees them only after a reviewer approved it. `ci.yml` and
`pages.yml` use none.

| Secret (environment `release`) | What | Setup step |
|---|---|---|
| `DEVELOPER_ID_P12_BASE64` | The "Developer ID Application" certificate with its private key, exported as .p12, base64 | 5 |
| `DEVELOPER_ID_P12_PASSWORD` | The .p12's password | 5 |
| `NOTARY_API_KEY_P8` | The App Store Connect team key `AuthKey_<KEYID>.p8`, its text as is (Zembil's key can be reused) | 6 |
| `NOTARY_API_KEY_ID` | The key's ID | 6 |
| `NOTARY_API_ISSUER_ID` | The team's issuer ID (UUID) | 6 |
| `SPARKLE_ED_PRIVATE_KEY` | Dikiz's own EdDSA update key (login keychain, account `works.halil.dikiz`), the line `generate_keys -x` writes | 7 |
| `HOMEBREW_TAP_DEPLOY_KEY` | The private half of an ed25519 SSH key; its public half is a write deploy key on `haliloncen/homebrew-tap` | 8 |

| Variable (repository) | Default when unset | Used by |
|---|---|---|
| `XCODE_DEVELOPER_DIR` | `/Applications/Xcode_27.0.app/Contents/Developer` | `ci.yml` swift, `release.yml` build |
| `RELEASE_XCODE_DEVELOPER_DIR` | `XCODE_DEVELOPER_DIR` | `release.yml` build |
| `RELEASE_MACOS_RUNNER` | `xcode-27` | `release.yml` build |
| `BUNDLE_ID` | `works.halil.dikiz` | `release.yml` prepare, build, verify |
| `HOMEBREW_TAP` | `haliloncen/tap` | `release.sh` (printed steps) |
| `HOMEBREW_TAP_REPO` | `haliloncen/homebrew-tap` | `release.yml` publish, check |
| `DMG_LAYOUT` | `finder` | `release.sh`: `plain` skips Finder's window layout |

How the job handles them: all seven are checked for being set first, without being written anywhere. The app is
built before any of them is used. Then the .p12 is decoded to a 0600 file, imported into a throwaway keychain in
`$RUNNER_TEMP` (only `codesign` and `security` may use the key) and deleted at once; the keychain is put in front of the
search list and removed, with the list restored, in an `always()` step. The .p8 and the Sparkle key are written with
`umask 077` and removed in an `always()` step. GitHub masks secret values in logs.

## One-time setup (the owner, in this order)

Each step is the owner's, by hand, once.

1. **Repository and its one commit.** The public history is one commit, "Dikiz 1.0.0", made from the reviewed tree with
   no parent; the local history (work e-mail address, internal notes, work branches) is never published. **Never push any
   other local branch to `haliloncen/dikiz`, never `--all`, `--mirror` or `--tags`.**
   - Review the tree (a commit, e.g. branch `release/1.0.0`): none of the internal notes of the drop list
     (`docs/publication.md`), no machine paths.
   - `scripts/release/publish-cut.sh --i-am-the-owner --identity-from <the Zembil checkout> --tree release/1.0.0`
     takes the public identity from the Zembil repository's **own** config (`git config --local user.name` and
     `user.email`; never the global one, which is the work address) and refuses an address the local history of this
     repository was written with. It scans the tree (private addresses of the local history, `/Users/<you>/`, the
     agents' and the workspace's folders written with `~` or relative, key files outside test fixtures, `.claude/` stop
     it; fake keys in fixtures, big files and internal notes are warnings to read, then `--accept-warnings`), then runs
     `scripts/prepub-scan.sh --release` on the same tree when the checkout has it (`--strict` unless
     `--accept-warnings`; a FAIL stops the cut). It makes the commit with the public identity on the local branch
     `public/main`, installs the **pre-push guard** and prints the next commands. It never pushes.
   - The pre-push guard (`scripts/release/pre-push-guard.sh`, installed as this repository's `pre-push` hook, where
     `git rev-parse --git-path hooks` says): every push is refused that sends a commit not grown from the public commit
     (any old local branch: about 30 `feat/*` branches carry the work address), a commit whose author or committer is
     not the public address (a commit made before the next step, with the global identity), or a tag not made with it.
     Never `git push --no-verify` in this repository.
   - Create `haliloncen/dikiz` on GitHub: public, empty (no README, licence or .gitignore). Then, as printed: set the
     public identity in this repository's own config (`git config user.name` / `user.email`: the repository has none
     of its own today, so a forgotten step would commit with the global work address, which the guard then refuses),
     `git remote add origin git@github.com:haliloncen/dikiz.git`, `git push -u origin public/main:main`;
     `git ls-remote origin` shows `refs/heads/main` and nothing else.
   - From then on every change is a branch from `origin/main` and a pull request. Bring work from old branches over as
     a diff (`git diff A B | git apply`), never with cherry-pick (it keeps the old author address).
   - That push starts the Website workflow; its `configure-pages` fails until step 3. Re-run it after step 3.
2. **Repository settings**:
   - Actions (Settings → Actions → General): allow actions created by GitHub only, and "Require actions to be pinned to
     a full-length commit SHA"; fork pull request workflows: require approval for all external contributors; workflow
     permissions: read only, "Allow GitHub Actions to create and approve pull requests" off.
   - Private vulnerability reporting (Settings → Advanced Security, "Code security" on older layouts → Private
     vulnerability reporting → Enable): `SECURITY.md` sends reports to `security/advisories/new`, which works only once
     this is on. Check: the Security tab shows **Report a vulnerability**.
3. **Pages and the domain** (in this order):
   - Settings → Pages → Source: **GitHub Actions**.
   - Account settings → Pages → Add a verified domain: `halil.works` (already verified for Zembil: nothing to do).
   - At the DNS host of `halil.works` (Cloudflare): `CNAME  dikiz  →  haliloncen.github.io.` (no repository name),
     proxy status **DNS only** (the grey cloud). A proxied record answers with Cloudflare's addresses: GitHub cannot
     issue the certificate and Enforce HTTPS never becomes available.
   - Check that it resolves before going on: `dig +short CNAME dikiz.halil.works` prints `haliloncen.github.io.`
     (and `dig +short dikiz.halil.works` GitHub's `185.199.108-111.153`, not Cloudflare's addresses).
   - **After the DNS record resolves**: Settings → Pages → Custom domain `dikiz.halil.works` → Save. GitHub checks DNS;
     when the certificate is issued (minutes to 24 h), tick **Enforce HTTPS**.
   - `site/public/CNAME` (one line, `dikiz.halil.works`) is the site's file; `pages.yml` checks it agrees.
   - Environment `github-pages` (GitHub creates it): deployment branches → `main` only.
   - Until the first release is published, the site's download buttons show GitHub's empty releases list, `brew
     install` does not find the cask yet and `/appcast.xml` is missing (`pages.yml` adds it from the Latest release).
     Keep the address to yourself until then, or do this step after the first release.
4. **Environments** (Settings → Environments), before the secrets: `gh secret set --env release` stores into an
   existing environment and fails without one. `release`: required reviewer `haliloncen`, "Prevent self-review" off
   (the owner tags and approves alone), deployment branches and tags → selected → tag rule `v*`; the secrets of steps
   5–8 go here. `release-dry-run`: no reviewers, no secrets. Check: `gh api repos/haliloncen/dikiz/environments --jq
   '.environments[].name'` prints both.
5. **Developer ID certificate**: Keychain Access → My Certificates → "Developer ID Application: Halil Öncen
   (3XSUL2TZW6)" with its key → Export… → .p12 with a strong password, into a private temporary folder (not Desktop or
   Documents: iCloud may upload them). `base64 -i <p12> | gh secret set DEVELOPER_ID_P12_BASE64 --env release --repo
   haliloncen/dikiz`, `gh secret set DEVELOPER_ID_P12_PASSWORD --env release --repo haliloncen/dikiz` (it asks), then
   delete the .p12 (`rm -P`).
6. **App Store Connect key**: Zembil's team key (Developer access) can be reused: the same three values from the password
   manager, `gh secret set NOTARY_API_KEY_P8 --env release --repo haliloncen/dikiz < AuthKey_<KEYID>.p8`, then
   `NOTARY_API_KEY_ID` and `NOTARY_API_ISSUER_ID`. A new key works the same way (App Store Connect → Users and Access →
   Integrations → Team Keys → +).
7. **Sparkle key** (Dikiz's own, never Zembil's): it is made once (`generate_keys --account works.halil.dikiz`, which
   prints the public key for `SUPublicEDKey`). At the screen (the keychain may ask; answer for `generate_keys` only),
   first check that the keychain's key is the one the app carries: no local rehearsal has signed with it, and a wrong
   key would only show at the first real release, between its two approvals.
   ```
   tools=$(scripts/release/sparkle-tools.sh)
   want=$(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' App/Info.plist)
   "$tools/generate_keys" -p --account works.halil.dikiz | grep -qxF "$want" && echo "same key: go on" || echo "NOT the app's key: stop"
   ```
   Only on "same key", back it up and hand it over from a private temporary folder:
   ```
   d=$(mktemp -d); chmod 700 "$d"
   "$tools/generate_keys" --account works.halil.dikiz -x "$d/key"
   gh secret set SPARKLE_ED_PRIVATE_KEY --env release --repo haliloncen/dikiz < "$d/key"
   ```
   Put the line into the password manager too, then `rm -P "$d/key"; rmdir "$d"`. Without this exact key no installed
   copy accepts an update; `release.sh` refuses any key that does not match the app's `SUPublicEDKey`. If a keychain
   window from an earlier attempt is still open, answer **Deny** there first.
8. **Tap deploy key**: the tap `haliloncen/homebrew-tap` exists (Zembil's). A key of Dikiz's own:
   ```
   d=$(mktemp -d); chmod 700 "$d"
   ssh-keygen -q -t ed25519 -N "" -C "dikiz release workflow" -f "$d/tap"
   gh repo deploy-key add "$d/tap.pub" --repo haliloncen/homebrew-tap --allow-write --title "dikiz release workflow"
   gh secret set HOMEBREW_TAP_DEPLOY_KEY --env release --repo haliloncen/dikiz < "$d/tap"
   rm -P "$d/tap" "$d/tap.pub"; rmdir "$d"
   ```
9. **Rulesets**: a tag ruleset for `v*` (restrict creations, updates and deletions, the owner on the bypass list; block
   force pushes); a branch ruleset for `main` (require a pull request; require the checks `Swift package and app`,
   `Website`, `Workflows and scripts` once they have run; block force pushes and deletion). The first push already
   runs CI on GitHub: read it before the tag (the this-Mac tests under "Which Swift tests run"; about 30 minutes for
   a round of fixes).
10. **First dry run**: Actions → Release → Run workflow → `1.0.0`, dry run ✓ → download `dikiz-1.0.0-dry-run`; it is the
    first run of the release build on the hosted runner, Finder's DMG layout and `brew audit`.

## Cutting a release

1. One pull request with `docs/release-notes/<version>.md` (or an annotated tag message later) and the website's
   version: `product.version` in `site/src/config.mjs` (the download button's words, the disk image's name, the
   changelog). `release.yml` refuses a tag that `site/src/config.mjs` does not match. The download buttons lead to the
   Latest release's page, never to a file of one version, so the site works before and after the release. Merge it with
   CI green.
2. Optional: a dry run for that version (Actions → Release → Run workflow).
3. Tag the merged commit of `main` and push the tag: `git tag -a v1.0.0 -m "Dikiz 1.0.0" <commit>` and
   `git push origin v1.0.0`.
4. Actions → Release: `prepare` runs; **approve `build`** (Review deployments → release). About 20–40 minutes: the
   build, then Apple's notary service twice (app and DMG, each at most `NOTARY_TIMEOUT` = 40 minutes).
5. Optional: download the artifact `dikiz-1.0.0` and look (open the DMG, `spctl -a -vv -t open
   --context context:primary-signature Dikiz-1.0.0.dmg`, the appcast item).
6. **Approve `publish`.** The GitHub release appears, the Website workflow runs, the tap gets `dikiz 1.0.0`; `check`
   waits until the website serves the new appcast.
7. Once by hand: `brew update && brew install --cask haliloncen/tap/dikiz` on a clean account; from the second release
   on, an older copy offers the update (Check for Updates…).

The build number needs no edit: `build-number.sh` makes it from the time (UTC `YYYYMMDDHHMM`), higher than the
appcast's newest. The marketing version comes from the tag.

A local rehearsal of the whole path, nothing uploaded: `scripts/release/release.sh 1.0.0 --unnotarized --identity
<SHA-1> --ed-key-file <a throwaway key from test-ed-key.swift> --ed-public-key <its public half>`, then
`verify-release.sh dist/1.0.0-unnotarized --version 1.0.0 --unnotarized --ed-public-key <…>`. Notarization runs only in
CI (no local notary credentials). A rehearsal's files are never uploaded, not even by hand: they are not notarized and
their update signature is a throwaway key's, which no installed copy accepts (`release.sh` ends with that reminder).

## Rolling back

Sparkle never offers a lower build, and a published release is never edited. With 1.1.0 bad and 1.0.0 before it:

- **Before approving `publish`**: reject the deployment. Nothing is public. Fix, delete the tag, tag again.
- **After `publish`**: mark it a pre-release (`gh release edit v1.1.0 --prerelease --repo haliloncen/dikiz`), check
  that Latest is on 1.0.0 (`gh release list`; else `gh release edit v1.0.0 --latest`), run the Website workflow
  (`gh workflow run pages.yml --ref main --repo haliloncen/dikiz`): the feed no longer lists 1.1.0. Revert the cask
  commit in the tap so new installs get 1.0.0.
- **Then fix forward** with 1.1.1: its appcast is built on the Latest release's, copies already on 1.1.0 update to it.
- The first release has nothing to roll back to: reject before `publish`, or fix forward with 1.0.1.
- Never delete a published release or its tag and never reuse a version: appcast items and cask history point at them.
- If the Sparkle key leaks: rotate it with a release signed by the old key that carries the new `SUPublicEDKey`.

## Scripts (`scripts/release/`)

Bash 3.2 compatible and shellcheck-clean; each has `--help`; the ones that touch the outside have `--dry-run`.

| Script | Does |
|---|---|
| `build-number.sh [previous…]` | UTC `YYYYMMDDHHMM`, above every number given (`BUILD_NOW` overrides the clock) |
| `bundle-id.sh` | The bundle id the sources declare (`App/target.yml`, `Config/*.xcconfig`, `$(VAR)` resolved) |
| `build-app.sh --version --build --out` | Clean Release build, ad hoc; undoes xcodebuild's LaunchServices registration of exactly its product; version, arm64 and macOS 26 gates |
| `sign-app.sh <app> <SHA-1\|->` | Inside-out signing and the per-piece check (above); removes Sparkle's XPC services from an app outside the sandbox |
| `make-dmg.sh <app> <dmg> [--identity] [--layout finder\|plain]` | The DMG: app, Applications link, background art (`packaging/dmg/background.swift`, 1x+2x), Finder layout (`layout.applescript`, two-minute limit), ULFO, signed |
| `notarize.sh <file> [--staple PATH]` | `notarytool submit --wait` with the API key (or a keychain profile), Apple's log on refusal, staple + validate |
| `keychain.sh setup\|cleanup` | The throwaway signing keychain; outputs identity, SHA-1, keychain |
| `sparkle-tools.sh` | Sparkle 2.11.0's `bin/` (the resolved package, the SwiftPM cache, or a pinned download) |
| `release.sh <version> [--dry-run\|--unnotarized]` | The whole release into `dist/<version>`; prints the owner's steps; uploads nothing |
| `verify-release.sh <dist> --version V` | Checks that folder from scratch (signatures, entitlements, App Group, Sparkle's version, XPC services and keys, the third-party notices, Gatekeeper, staples, DMG contents, appcast and EdDSA, cask and its zap lines); writes `SHA256SUMS.txt` |
| `appcast.py add\|newest\|top\|markdown\|brew-macos` | The Sparkle appcast (standard library only) |
| `fetch-appcast.sh --repo --out` | The Latest release's appcast, checked |
| `release-notes.sh <version> --out` | Notes file, else the annotated tag message |
| `write-cask.sh fill\|tap` | Fills `packaging/homebrew/dikiz.rb` from the signed app and the DMG; writes it into a tap checkout and commits (never pushes) |
| `ed25519-verify.swift`, `test-ed-key.swift` | Checks an EdDSA signature against a public key; makes a throwaway key (rehearsals and dry runs only) |
| `publish-cut.sh --i-am-the-owner` | The one-commit public history (setup step 1): identity from `--identity-from`'s own config, the tree scan and `prepub-scan.sh --release`, the commit, the pre-push guard; refuses without the flag; never pushes |
| `pre-push-guard.sh` | The template of the pre-push hook `publish-cut.sh` installs: only commits grown from the public commit and made with the public address are pushed |

## Security notes

- Only `actions/*`, each pinned to a full commit SHA with its version in a comment; actionlint and XcodeGen are
  checksum-pinned downloads, Sparkle's tools too.
- `permissions: {}` per workflow, the minimum per job; `persist-credentials: false` on every checkout but the tap's.
- No `pull_request_target`, no secrets in `ci.yml` or `pages.yml`; workflow inputs reach shell steps only via `env:`.
- Signing secrets only in the `release` environment, behind the owner's approval, reachable only from `v*` tags that only
  the owner can create; real releases only from commits on `main`.
- Pull-request code runs only on GitHub-hosted runners; only `release.yml`'s build has a runner variable.
- Release builds use no cache.
- The DMG carries a build provenance attestation (`gh attestation verify Dikiz-1.0.0.dmg --repo haliloncen/dikiz`).
- Nothing in the scripts names a machine path, a person's address or a key; `publish-cut.sh` scans the tree for them.

## Local rehearsal

Before a release, on the release tree (a commit, clean), Xcode 27 and Homebrew. Nothing is uploaded, and the files it
makes are never published (not notarized, the update signed with a throwaway key):

- The gates CI runs: `scripts/gen-catalog --check`, `dikiz-host-tool strings --check` and `notices --check`,
  `scripts/l10n-scan.py --check`, `scripts/test.sh` and `scripts/test.sh --budgets` (minutes on an M-series Mac; the `ThisMac` tests read
  this Mac's LaunchServices and fail on purpose while an older Dikiz with another bundle id is registered: remove it
  with `scripts/unregister.sh` first), the site's `check:i18n`, `build` and `npm test`, actionlint on the three
  workflows, shellcheck on the bash scripts (`zsh -n` on the zsh ones) and `scripts/prepub-scan.sh --release`.
- `release.sh <version> --unnotarized --identity <SHA-1>` with the Developer ID certificate, then the update signed with
  a throwaway key (`test-ed-key.swift`, `--ed-key-file`, `--ed-public-key`): the release build and its platform gate,
  Sparkle's XPC services removed (the app is not sandboxed), 20 pieces signed inside out with the hardened runtime and
  a secure timestamp, the DMG signed, the update signature checked, the appcast, the cask.
- `verify-release.sh --unnotarized --ed-public-key <the throwaway key>`: no problem. Expected notes: Gatekeeper says
  `source=Unnotarized Developer ID` and there is no ticket (notarization runs only in CI), and one warning, the
  throwaway key (a real release refuses any key but the app's `SUPublicEDKey`).
- `brew audit --cask --strict` and `brew style` on the cask in a throwaway tap (`brew trust` first; untrust and untap
  afterwards).
- LaunchServices and pluginkit list no copy from the rehearsal folders afterwards (`build-app.sh` unregisters its own).
- The refusals were tried once when the scripts were written: a build not newer than the appcast's newest, a wrong cask
  sha256, a wrong public key, another bundle id, an extension re-signed without its sandbox, a real-mode check of an
  unnotarized folder, a Sparkle pin other than the embedded framework, the XPC services put back, a cask without the App
  Group's Application Scripts line; `publish-cut.sh` and the pre-push guard against their wrong inputs.

Not checkable here: anything on GitHub (the hosted runner, approvals, Pages, the tap push), notarization and stapling,
Finder's DMG layout on a runner, and the real update key (only the owner's keychain has it; setup step 7 checks it).
