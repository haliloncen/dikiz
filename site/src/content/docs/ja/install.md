---
title: "{app} をインストールする"
description: アプリをダウンロードし、アプリケーションフォルダに移動して、一度開きます。
section: start
order: 1
---

## 必要なもの

- macOS {macos} 以降の、Appleシリコン搭載の Mac。
- 初回起動後に[機能拡張をオンにする](/docs/enable-extensions/)ための数分間。

## ディスクイメージをダウンロードする

1. [ホームページ](/#install)からディスクイメージ（DMG）をダウンロードします。すべてのバージョンとチェックサムは [GitHub のリリースページ](https://github.com/haliloncen/dikiz/releases)にもあります。
2. 開いて、{app} を**アプリケーション**フォルダにドラッグします。
3. ディスクイメージを取り出します。

{app} は Apple の審査を経て公証済みで、Developer ID の署名も付いているため、Gatekeeper は警告を出さずに起動を許可します。

## Homebrew でインストールする

```sh
brew install --cask {tap}
```

{app} は自分でアップデートするため、`--greedy` を付けない限り `brew upgrade` の対象になりません。[アップデート](/docs/updates/)を参照してください。

## 一度開く

アプリケーションフォルダから {app} を開きます。macOS は、アプリを初めて開いたときに Quick Look 機能拡張を登録します。アプリを開いたままにしておく必要はありません。アプリでは、設定を変えたり、どのファイルにどのプレビューが応答しているかを確認したりできます。

次に、システム設定で[機能拡張をオンにします](/docs/enable-extensions/)。

> [!TIP]
> {app} はアプリケーションフォルダに置いたままにしてください。macOS は登録済みのアプリの中から Quick Look 機能拡張を探します。アプリを移動したら、新しい場所からもう一度開いてください。
