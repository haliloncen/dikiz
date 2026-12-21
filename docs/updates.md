# Updates

Dikiz updates itself with [Sparkle](https://sparkle-project.org) 2.11.0 (MIT, SwiftPM binary, pinned exactly in
`project.yml`, the version Zembil 1.0.0 ships). Distribution: a notarized DMG on GitHub Releases and the Homebrew cask
`haliloncen/tap/dikiz`; the release pipeline is in docs/ci.md.

## What the user sees

- **Once a day** Dikiz asks `https://dikiz.halil.works/appcast.xml` whether a newer version exists
  (`SUEnableAutomaticChecks`, `SUScheduledCheckInterval` 86400), **downloads it in the background** and **installs it
  when Dikiz quits** (`SUAutomaticallyUpdate`). All are Info.plist defaults (Zembil's); the user's own choice lives in
  Sparkle's user defaults. Dikiz is a settings app that need not stay open, so the check runs while the app runs.
- **Sparkle's standard window** (`SPUStandardUpdaterController`) says everything else: an update found by "Check Now"
  or "Check for Updates…", its notes, the download, Install and Relaunch, and its checkbox for installing
  automatically. Dikiz has no update UI of its own beyond the menu item and About's group.
- **App menu**: "Check for Updates…" under "About Dikiz", dimmed while a check runs.
- **About → Updates** (under the hero's two sentences, above the third-party software, as Zembil's About has its update
  rows under the version; `Panes/UpdatesGroup.swift`, from the glass kit only): the switch "Check for updates
  automatically" with what it does and that Dikiz sends nothing else, then "Check Now" with the line "Last checked for
  updates on …" / "Not checked for updates yet." / "Checking for updates…" beside it. Not in General: General stands
  whole at 820 × 600 (`generalFitsTheFirstSize`), and the group does not fit there.
- Without an updater (below) there is no menu item and no Updates group.

## Privacy

Dikiz contacts the network **only to check for updates**: the appcast above, and the update archive from GitHub
Releases when there is one. It never sends a file, a file name or anything read from a file; Sparkle's system profile
(`SUEnableSystemProfiling`) stays off, so the request carries only what any HTTP client sends (Sparkle's user agent
with the app's name and version). The extensions never reach the network at all (docs/architecture.md, "App
behaviour"). About says it in one sentence (`aboutPrivacy`), its Updates group again in the switch's footnote
(`updatesAutomaticFootnote`), and the README's "Privacy" in the same words as here.

## When there is no updater

`UpdateMode.resolve` (`DikizHost/Updates/Updater.swift`) decides once at launch (`AppUpdates.make`,
`App/Sources/Updates/SparkleUpdater.swift`). The updater is **off**, with no Sparkle object, no check, no connection,
no menu item and no Updates group, in:

- **debug builds** (`#if DEBUG`: `scripts/build.sh` without an argument, Xcode's Debug);
- **test runs** (XCTest loaded, or an `XCTest…` variable in the environment);
- a launch with **`--no-updates`** (agents, pictures, demos of a release build);
- a build without an https `SUFeedURL` or without a 32-byte `SUPublicEDKey`.

`UpdatesTests.thisTestRunMakesNoUpdater` holds the second rule; the package never links Sparkle at all
(`UpdatesTests.sparkleIsTheAppsAlone`): only the app target does (`App/target.yml`).

## The key

The EdDSA key pair is Dikiz's own, made with Sparkle's `generate_keys --account works.halil.dikiz` on
2026-12-20. The **private** key is in the owner's login keychain under the account `works.halil.dikiz`; it is never in
the repository, never printed. The public key is in `App/Info.plist` and `UpdateConfiguration.publicKey`
(`UpdatesTests` holds them equal):

```
SUPublicEDKey  Awti9INe1Gvije4u5DICl7hPMh7ldSKQMHo2SMJFYqg=
```

Print it again: `generate_keys -p --account works.halil.dikiz`; it must be the `SUPublicEDKey` above (docs/ci.md,
setup step 7, compares the two). **Back it up once** and give it to CI (owner, from a private temporary folder, never
the Desktop or Documents: iCloud Drive may upload the file before it is deleted):

```sh
d=$(mktemp -d); chmod 700 "$d"
"$(scripts/release/sparkle-tools.sh)/generate_keys" --account works.halil.dikiz -x "$d/key"
gh secret set SPARKLE_ED_PRIVATE_KEY --env release --repo haliloncen/dikiz < "$d/key"
# put the single line into the password manager, then:
rm -P "$d/key"; rmdir "$d"
```

Without it no installed copy accepts an update again. The first use of the key from another binary (`sign_update`,
or `generate_keys` from another folder) may show a keychain prompt; answer "Always Allow". Forks use their own bundle
id, feed and key.

## Version and build number

- `CFBundleShortVersionString` = `MARKETING_VERSION`: 1.0.0, then 1.0.1, 1.1.0 and so on.
- `CFBundleVersion` = `CURRENT_PROJECT_VERSION`, compared by Sparkle as a number. A release passes the UTC minute,
  `YYYYMMDDHHMM`, on xcodebuild's command line (`scripts/release/build-number.sh`, never smaller than or equal to the
  build before it). `Config/Base.xcconfig` keeps a small number (the owner's build count) as the fallback of local
  builds: far below any release number, so Sparkle always offers a release to a local build and never the reverse.

## Packaging and signing

Xcode embeds `Sparkle.framework` in `Contents/Frameworks` (a SwiftPM binary product of the app target) and signs it.
Dikiz is not sandboxed, so Sparkle installs without its XPC services. A release signs every Sparkle piece again,
inside out, with the Developer ID and a timestamp (`scripts/release/sign-app.sh`, docs/ci.md). The notices list
Sparkle with its licence (`ThirdPartyNotices.json`, `components.json` → `linked`, held to `project.yml`'s pin).

## Files

- `Packages/DikizKit/Sources/DikizHost/Updates/Updater.swift`: `UpdateConfiguration`, `UpdateMode`, `UpdateState`,
  `Updater`, `DisabledUpdater`, `FakeUpdater`, `UpdatesModel` (ported from Zembil's UpdateKit, Apache 2.0, NOTICE).
- `Packages/DikizKit/Sources/DikizHost/Updates/CheckForUpdatesCommand.swift`: the menu item.
- `Packages/DikizKit/Sources/DikizHost/Panes/UpdatesGroup.swift`: About's group.
- `App/Sources/Updates/SparkleUpdater.swift`: Sparkle behind `Updater`; `AppUpdates.make`.
- `App/Info.plist`: `SUFeedURL`, `SUPublicEDKey`, `SUEnableAutomaticChecks`, `SUAutomaticallyUpdate`,
  `SUScheduledCheckInterval`, `SUVerifyUpdateBeforeExtraction`.
- Tests: `Tests/DikizHostTests/UpdatesTests.swift` (Info.plist, modes, model, About's group, the menu item, the
  project's wiring; `IdentityTests`: the bundle id, App Group and version).

## Not tested

- A real check against the published appcast, a download and an install by Sparkle: the appcast exists only after
  the first release; a test that installs would replace an app.
- Sparkle's window in the running app: the app is never shown on screen by the agents.
