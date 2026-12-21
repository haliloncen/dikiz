---
title: Supported file types
description: Every kind of file {app} previews, with its extensions and the version that brings it.
section: files
order: 1
---

<!-- for editors only, never shown on the page
data   src/data/types.json draws the tables; `npm run types` makes it from the app's catalog (Catalog/*.yaml)
mind   a family's table appears where its <div data-types="…"></div> line stands: one line per family, the same lines in the same order in every language
-->

**1.0** marks the kinds of file the first version previews, and **Later** the ones planned after it. Press <kbd>⌘</kbd><kbd>F</kbd> to find an extension on this page, or <kbd>/</kbd> to search all the docs.

## Markdown and documents

<div data-types="markdown"></div>

## Code and config

<div data-types="code"></div>

## 3D printing and CAD

<div data-types="3d-printing"></div>

## Archives, apps and packages

<div data-types="archives"></div>

## Data and tables

<div data-types="data"></div>

## Media and design

<div data-types="media"></div>

## Ebooks and comics

<div data-types="books"></div>

## Diagrams

<div data-types="diagrams"></div>

## Text, folders and the rest

<div data-types="text"></div>

## Files {app} leaves to macOS

macOS already shows these well, so {app} does not ask for them: photos and images such as PNG, JPEG, HEIC, WebP and GIF; PDF and HTML; Office and iWork documents; MP3, AAC and WAV audio; MP4 and MOV video; TTF and OTF fonts; USDZ models.

## When macOS keeps a type for itself

For a few types macOS has a preview of its own: Markdown, JSON, XML, property lists and plain text, and STL, OBJ and PLY models. {app} asks for them too, but macOS decides which preview Finder uses. The app's diagnostics show which one answered; see [Settings](/docs/settings/).

> [!NOTE]
> macOS gives `.ts` files the type of MPEG video. {app} looks inside and previews TypeScript as code, but Finder's thumbnail for these files stays the video icon.
