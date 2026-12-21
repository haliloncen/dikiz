---
title: Questions and answers
description: Price, Macs, Apple's own previews, other Quick Look apps, and the name.
section: help
order: 2
---

## Does {app} cost anything?

No. {app} is free and open source under the [Apache 2.0](https://github.com/haliloncen/dikiz/blob/main/LICENSE) licence. See [About](/about/).

## Which Macs does it run on?

Any Mac with Apple silicon and macOS {macos} or later. Since macOS 15 the old Quick Look plug-ins (`.qlgenerator`) no longer load; {app} is built on the newer Quick Look extensions that replaced them.

## Where do I get it?

Download the disk image from the [homepage](/#install), or install it with Homebrew. [Install {app}](/docs/install/) walks you through both. {app} then keeps itself up to date; see [Updates](/docs/updates/).

## Does it replace Apple's previews?

Only where it does better. Files macOS already shows well, such as photos, PDFs, Office documents and video, are left alone. For Markdown, JSON, plain text and a few other types macOS has a preview of its own; {app} asks for them too, and macOS decides which one Finder uses. See [Supported file types](/docs/file-types/).

## Does it work with other Quick Look apps?

Yes, but when two apps want the same type, macOS picks one. Turn off the extensions you do not want in System Settings; see [Troubleshooting](/docs/troubleshooting/).

## Does it read my files or send anything?

It reads a file only to draw its preview, inside Apple's sandbox, and previews never load anything from the network. The app itself only checks for updates, and you can turn that off. It collects nothing. See [Privacy and security](/docs/privacy-security/).

## Can it edit files?

No. Quick Look only shows files; {app} never changes them.

## Why is a thumbnail light when my Mac is dark?

Finder does not tell extensions which look it is in, and it keeps the thumbnails it has drawn, so thumbnails are a neutral light card. Previews do follow your Mac's look. See [Finder thumbnails](/docs/thumbnails/).

## Can I ask for a file type?

Yes: open an issue on [GitHub](https://github.com/haliloncen/dikiz/issues). The [supported file types](/docs/file-types/) page shows what {app} previews now and what is planned for later.

## What does the name mean?

*{app}* is Turkish for a quick peek through a gap, which is what Quick Look is for.
