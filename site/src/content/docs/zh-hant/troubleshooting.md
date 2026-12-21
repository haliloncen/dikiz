---
title: 疑難排解
description: 預覽沒有出現、顯示不對或來自其他 App 時該怎麼辦。
section: help
order: 1
---

## 檔案沒有預覽，或只有一般預覽

依序檢查這個列表；大多數問題在第一步或第二步就能解決。

1. **延伸功能已關閉**。打開「系統設定 › 一般 › 登入項目與延伸功能 › 快速查看」，確認該類別的 {app} 項目已開啟。請參閱[開啟延伸功能](/docs/enable-extensions/)。
2. **該類別在 App 中已關閉**。打開 {app}，在[設定](/docs/settings/)中檢查它的開關。
3. **快速查看還沒有察覺**。在 {app} 的「一般」中按一下**重新整理快速查看**，或在終端機中重新載入它的延伸功能列表和縮覽圖：

   ```sh
   qlmanage -r
   qlmanage -r cache
   ```

   接著重新開啟 Finder：按住 <kbd>⌥</kbd>，按住 Control 鍵並按一下 Dock 中的 Finder，然後選擇**重新開啟**。
4. **{app} 不在 macOS 預期的位置**。確認它在**應用程式**檔案夾中，並打開一次。
5. **是另一個預覽做出了回應**。App 的「診斷」部分會顯示哪個延伸功能在回應該檔案；見下文。

## 出現的是另一個 App 的預覽

當兩個 App 為同一類型提供延伸功能時，macOS 會選擇其中一個。在「系統設定 › 一般 › 登入項目與延伸功能 › 快速查看」中，針對你希望由 {app} 顯示的類型，關閉另一個 App 的延伸功能，然後執行 `qlmanage -r`。

## Markdown、JSON 或純文字看起來仍是 Apple 的預覽

macOS 內建 Markdown、JSON、XML、屬性列表和純文字的預覽。{app} 也申請了這些類型，但由 macOS 決定使用哪個預覽，而且不同版本的 macOS 可能不同。{app} 的「診斷」部分會告訴你是哪一個在回應。只要「一般」中的**使用 {app} 預覽 STL、OBJ 和 PLY 檔案**處於開啟狀態，STL、OBJ 和 PLY 模型就交給 {app}。

## `.ts` 檔案顯示為影片圖像

macOS 將 `.ts` 檔案歸為 MPEG 影片類型，因為影片串流也使用同一個副檔名。按下<kbd>空白鍵</kbd>時，{app} 會查看檔案內容並將 TypeScript 預覽為程式碼，但 Finder 的縮覽圖仍是影片圖像。`.mts` 和 `.cts` 檔案也是如此。

## 縮覽圖過時了

Finder 會保留已經繪製的縮覽圖。執行 `qlmanage -r cache` 並重新開啟 Finder；請參閱[Finder 縮覽圖](/docs/thumbnails/)。

## 大檔案只顯示開頭

這是大檔案的上限，頂部的提示會說明顯示了多少。要看完整內容，請在 App 中打開該檔案。

## 檔案提示內容不予顯示

{app} 識別出了私鑰或憑證檔案，刻意不顯示它。請參閱[隱私權與安全性](/docs/privacy-security/)。

## 在終端機中檢查

若要在不使用 Finder 的情況下查看預覽，請執行：

```sh
qlmanage -p ~/Desktop/notes.md
```

按 <kbd>esc</kbd> 鍵關閉視窗。若要列出 macOS 所看到的 {app} 預覽延伸功能：

```sh
pluginkit -m -p com.apple.quicklook.preview | grep {bundle}
```

名稱前面的 `+` 表示你已開啟它，`-` 表示你已關閉它。
