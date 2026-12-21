---
title: "解除安裝 {app}"
description: 移除 App、它的設定和縮覽圖，讓 Finder 恢復使用自己的預覽。
section: help
order: 3
---

## 移除 App

1. 打開 {app}，在「一般」中關閉**使用 {app} 預覽 STL、OBJ 和 PLY 檔案**。Apple 內建的 3D 預覽會恢復；否則即使刪除了 App，macOS 也會讓它保持關閉。
2. 如果 {app} 正在執行，請結束它。
3. 將 {app} 從**應用程式**移到垃圾桶。
4. 在終端機中重新載入快速查看及其縮覽圖：

   ```sh
   qlmanage -r
   qlmanage -r cache
   ```

5. 重新開啟 Finder：按住 <kbd>⌥</kbd>，按住 Control 鍵並按一下 Dock 中的 Finder，然後選擇**重新開啟**。

Finder 會恢復使用 macOS 為這些檔案提供的預覽和圖像。如果你是用 Homebrew 安裝的，請執行 `brew uninstall --cask {tap}`，取代第 2 步和第 3 步。

> [!WARNING]
> 如果已經刪除了 {app}，而 STL、OBJ 或 PLY 檔案沒有 3D 預覽，請在終端機中執行 `pluginkit -e default -i com.apple.HydraQLPreviewExtension`，重新開啟 Apple 的預覽。

## 移除設定

設定儲存在 App Group 容器中。如果也要移除它們，請在移除 App 後把這個檔案夾移到垃圾桶：

```text
~/Library/Group Containers/{group}
```

在 Finder 中，選擇**前往 › 前往檔案夾**（<kbd>⇧</kbd><kbd>⌘</kbd><kbd>G</kbd>），貼上路徑，然後把檔案夾移到垃圾桶。使用 Homebrew 時，`brew uninstall --zap --cask {tap}` 會連同設定和快取一起移除 App。

> [!TIP]
> 如果只是想暫時不用 {app} 而不移除它，請在「系統設定 › 一般 › 登入項目與延伸功能 › 快速查看」中關閉它的各個項目。
