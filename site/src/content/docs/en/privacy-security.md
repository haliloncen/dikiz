---
title: Privacy and security
description: What {app} reads, what it never does, and how it keeps secrets out of sight.
section: app
order: 2
---

<!-- for editors only, never shown on the page
app    sandbox, no network, nothing executed, SecretSniff, masking; limits for archives; os.Logger with paths kept private (SECURITY.md, docs/architecture.md)
app    the update check (Sparkle 2, App/Info.plist: SUFeedURL https://dikiz.halil.works/appcast.xml, once a day, no system profile) is the app's only network use
mind   the secret files named here follow the app's SecretSniff list; change the two together
-->

Quick Look opens files you have not opened yet, sometimes files you have just downloaded. {app} is built so that looking at a file is always safe.

## The network: only the update check

{app}'s extensions run in Apple's sandbox and never load anything from the internet: Mermaid, math and diagrams are drawn by code inside the app. Three extensions (Markdown, Diagram and Media) carry Apple's outgoing-network permission only because WebKit, which draws their pages, cannot start its helper processes without it. Every request from those pages is blocked by a content rule list and a Content-Security-Policy, so nothing is fetched.

The app itself makes one kind of request: once a day while it is open, it asks `dikiz.halil.works` whether there is a new version, and downloads an update from the project's releases on GitHub. Like any update check, the request tells the server which version of {app} and of macOS you have, and nothing about your files. You can turn the check off; see [Updates](/docs/updates/). {app} has no analytics and sends nothing else anywhere.

## Nothing in a file is run

- Scripts in Markdown, HTML and SVG files do not run; only {app}'s own drawing code does.
- XML files do not load outside definitions or entities.
- Archives are read, never unpacked to disk, and nothing inside them is opened by another app.
- Binaries are read as data: their architectures and libraries are listed, but no code is loaded.

## Secret files are never shown

Before showing any text, {app} checks whether the file holds a secret, by its contents and by its name:

- private keys (PEM, OpenSSH and PuTTY keys), and files named like `id_rsa` or `id_ed25519`;
- `kubeconfig` files with client keys or tokens;
- AWS credentials, `.netrc`, `.pgpass` and `.htpasswd` files;
- `.key`, `.p8`, `.p12` and `.pem` files that hold a private key.

For these files the preview shows only a card that says the contents are not shown, and no thumbnail is drawn. This cannot be turned off.

The check covers everything a preview shows, not only the start of the file: the end of a long log, a file inside an archive, the decoded parts of a web archive or notebook, and the text of a diagram.

## Hidden values

- `.env` files and templates such as `.env.example` show their keys, with the values hidden until you click **Show values**. You can change this in [Settings](/docs/settings/).
- Cookies in HAR files, passwords in configuration profiles and keys in VPN files are hidden too.
- Kubernetes Secret manifests and files named like `secrets.yaml` show their keys with every value hidden; password, token and API-key values in other YAML, JSON, TOML and INI files are hidden the same way. **Show values** reveals them.
- In every other text, code and configuration file, including shell startup files like `.zshrc`, property lists, Markdown and files inside archives, known token formats (such as GitHub, Slack and Stripe tokens and AWS access keys), passwords in URLs and the values of variables named like a password or token are always hidden, whatever the setting. In a code preview, **Show values** reveals them for that one look.

## Where macOS shows the file

Some types stay with Apple's own extensions: macOS keeps the previews of `.txt`, `.csv` and `.svg`, and often the thumbnails of `.py`, `.md`, `.json` and `.log` (see [Finder thumbnails](/docs/thumbnails/)). What Apple shows is outside {app}'s protection: a private key in such a file can appear in its preview or icon, and Apple's SVG preview can load images and styles from the internet.

## Archives that try tricks

Archive previews warn about entries with `../` or absolute paths, names with right-to-left characters, and archives that would grow far beyond their size when unpacked. Archives inside archives are opened two levels deep at most, and every listing has a limit on time, entries and bytes.

## Logs

{app} writes to the system log only what helps find a fault, such as how long a preview took. Paths and file contents are marked private, so they do not appear in logs you share.
