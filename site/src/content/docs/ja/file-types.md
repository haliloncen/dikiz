---
title: 対応しているファイルの種類
description: "{app} がプレビューするファイルの種類と、その拡張子、対応するバージョンの一覧です。"
section: files
order: 1
---

**1.0** は最初のバージョンで表示できる種類、**今後** はその後に予定している種類です。<kbd>⌘</kbd><kbd>F</kbd> でこのページ内の拡張子を、<kbd>/</kbd> でドキュメント全体を検索できます。

## Markdown と文書

<div data-types="markdown"></div>

## コードと設定ファイル

<div data-types="code"></div>

## 3D プリントと CAD

<div data-types="3d-printing"></div>

## アーカイブ、アプリ、パッケージ

<div data-types="archives"></div>

## データと表

<div data-types="data"></div>

## メディアとデザイン

<div data-types="media"></div>

## 電子書籍とコミック

<div data-types="books"></div>

## ダイアグラム

<div data-types="diagrams"></div>

## テキスト、フォルダ、その他

<div data-types="text"></div>

## {app} が macOS に任せるファイル

以下は macOS がすでにうまく表示できるので、{app} は扱いません。PNG、JPEG、HEIC、WebP、GIF などの写真や画像、PDF と HTML、Office と iWork の書類、MP3、AAC、WAV のオーディオ、MP4 と MOV のビデオ、TTF と OTF のフォント、USDZ モデル。

## macOS が自分で扱う種類

いくつかの種類には macOS 自身のプレビューがあります。Markdown、JSON、XML、プロパティリスト、プレーンテキスト、そして STL、OBJ、PLY モデルです。{app} もこれらを扱おうとしますが、Finder がどちらのプレビューを使うかは macOS が決めます。どちらが応答したかはアプリの診断で確認できます。[設定](/docs/settings/)を見てください。

> [!NOTE]
> macOS は `.ts` ファイルを MPEG ビデオの種類として扱います。{app} は中身を確かめて TypeScript をコードとしてプレビューしますが、これらのファイルの Finder のサムネールはビデオのアイコンのままです。
