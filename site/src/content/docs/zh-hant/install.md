---
title: "安裝 {app}"
description: 下載 App，將它移到「應用程式」檔案夾，然後打開一次。
section: start
order: 1
---

## 你需要什麼

- 一台配備 Apple 晶片、安裝 macOS {macos} 或以上版本的 Mac。
- 首次啟動後，花幾分鐘[開啟延伸功能](/docs/enable-extensions/)。

## 下載磁碟映像檔

1. 從[首頁](/#install)下載磁碟映像檔（DMG）。所有版本及其檢查碼也在 [GitHub 的發行頁面](https://github.com/haliloncen/dikiz/releases)上。
2. 打開它，將 {app} 拖到**應用程式**檔案夾。
3. 退出磁碟映像檔。

Apple 已檢查並公證 {app}，它也帶有 Developer ID 簽章，所以 Gatekeeper 會直接放行，不顯示警告。

## 或使用 Homebrew 安裝

```sh
brew install --cask {tap}
```

{app} 會自己更新，所以除非加上 `--greedy`，否則 `brew upgrade` 會略過它。見[更新](/docs/updates/)。

## 打開一次

從「應用程式」檔案夾打開 {app}。macOS 會在 App 第一次打開時註冊它的快速查看延伸功能；你不需要讓它一直執行。你可以在 App 中更改設定，並查看哪個預覽在回應哪個檔案。

接著在系統設定中[開啟延伸功能](/docs/enable-extensions/)。

> [!TIP]
> 請將 {app} 保留在「應用程式」檔案夾中。macOS 會在已註冊的 App 中尋找快速查看延伸功能；如果你移動了 App，請從新位置再打開一次。
