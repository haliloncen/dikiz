# Security

## Reporting a vulnerability

Please report security problems **privately**, through GitHub's private vulnerability reporting:
[Report a vulnerability](https://github.com/haliloncen/dikiz/security/advisories/new) (the repository's **Security**
tab → **Report a vulnerability**). Do not open a public issue for them.

Please include what you found, the version of Dikiz (About shows it) and of macOS, and the steps to reproduce it. If a
file triggers the problem, attach a small file made for the purpose, never one with real data in it. You will get an
answer as soon as possible; a fix goes out as a new release, and the advisory is published with it, with credit to you
if you want it.

## Supported versions

Only the latest release gets security fixes. Dikiz looks for a new version at most once a day, and only while it is
open: it is a settings app that need not run, so the extensions get a fix once you open Dikiz again (or choose Check for
Updates…). With Homebrew, `brew upgrade --cask --greedy dikiz` fetches it too.

## What is in scope

Anything in this repository: the app and its Quick Look extensions, the update path (the appcast at
`dikiz.halil.works`, the EdDSA signatures of the updates, the release workflows), the Homebrew cask and the website. Dikiz
reads files that come from anywhere (a download, an e-mail attachment, an archive), so of particular interest:

- a file whose preview or thumbnail crashes an extension, hangs it, or makes it use memory or time without bound
  (archives that expand without end, deeply nested data, huge images);
- a file that makes a preview load something from the network, run code, or reach outside the extension's sandbox; the
  web-based previews (Markdown, diagrams, some media) must never run the document's own scripts or fetch anything;
- secrets shown although masking is on: values in `.env` files, private keys and credential files, passwords and tokens
  in configuration, code and URLs (Settings → General → Privacy);
- the settings app opening, changing or deleting something the user did not ask for;
- updates: anything that would let an update be installed without a valid signature.

Problems in a dependency itself (libarchive, OpenEXR, Sparkle, KaTeX, Mermaid and the others in [NOTICE](NOTICE)) are
best reported to that project as well. Problems in macOS's own Quick Look go to Apple.
