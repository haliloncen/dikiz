---
title: "{app} をアンインストールする"
description: アプリ、設定、サムネールを削除し、Finder を標準のプレビューに戻します。
section: help
order: 3
---

## アプリを削除する

1. {app} を開き、「一般」で**STL、OBJ、PLY ファイルを {app} でプレビュー**をオフにします。Apple 標準の 3D プレビューが戻ります。こうしないと、アプリを削除した後も macOS はそれをオフのままにします。
2. {app} が開いていれば終了します。
3. {app} を**アプリケーション**からゴミ箱に移動します。
4. ターミナルで Quick Look とサムネールを読み込み直します。

   ```sh
   qlmanage -r
   qlmanage -r cache
   ```

5. Finder を再度開きます。<kbd>⌥</kbd> を押しながら Dock の Finder を Control キーを押しながらクリックし、**再度開く**を選びます。

Finder は、それらのファイルについて macOS 標準のプレビューとアイコンに戻ります。Homebrew でインストールした場合は、手順 2 と 3 の代わりに `brew uninstall --cask {tap}` を実行してください。

> [!WARNING]
> {app} をすでに削除していて、STL、OBJ、PLY ファイルに 3D プレビューが出ない場合は、ターミナルで `pluginkit -e default -i com.apple.HydraQLPreviewExtension` を実行して Apple のプレビューをオンに戻してください。

## 設定を削除する

設定は App Group コンテナに保存されています。設定も削除するには、アプリを削除したあとで次のフォルダをゴミ箱に移動します。

```text
~/Library/Group Containers/{group}
```

Finder で**移動 › フォルダへ移動**（<kbd>⇧</kbd><kbd>⌘</kbd><kbd>G</kbd>）を選び、パスをペーストして、フォルダをゴミ箱に移動します。Homebrew の場合は、`brew uninstall --zap --cask {tap}` でアプリを設定やキャッシュごと削除できます。

> [!TIP]
> {app} を削除せずにしばらく使うのをやめたいときは、システム設定 › 一般 › ログイン項目と機能拡張 › Quick Look で項目をオフにしてください。
