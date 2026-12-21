---
title: 開啟延伸功能
description: 在系統設定中允許 macOS 使用 {app} 的預覽和縮覽圖。
section: start
order: 2
---

macOS 只有在你開啟 App 的快速查看延伸功能之後才會執行它們。{app} 為每類檔案提供一個預覽延伸功能，另有幾個用於縮覽圖，因此你可以只保留想要的那些。

## 開啟延伸功能

1. 打開**系統設定**。
2. 選擇**一般**，然後選擇**登入項目與延伸功能**。
3. 捲動到**延伸功能**。如果列表依 App 排序，請選擇**依類別**。
4. 按一下**快速查看**旁邊的資訊按鈕 <kbd>ⓘ</kbd>。
5. 開啟你想要的 {app} 項目，然後按一下**完成**。

{app} App 中有一個**打開「登入項目與延伸功能」**按鈕，可以直接帶你到第 3 步。

現在在 Finder 中選擇一個檔案，例如一篇 Markdown 筆記或一個 3MF 專案，然後按下<kbd>空白鍵</kbd>。

## 有哪些項目

| 項目 | 預覽什麼 |
|---|---|
| Markdown | Markdown、MDX、R Markdown、Quarto、Jupyter 筆記本、Mermaid |
| Code | 原始碼、設定檔、日誌、差異、點檔案、`.env` 檔案、JSON |
| Plain | 沒有副檔名的檔案，以及沒有其他延伸功能認領的檔案 |
| 3D Print | 3MF、G-code、STL、OBJ、PLY、glTF |
| Data | CSV 和 TSV、屬性列表、在地化檔案、SQLite、HAR |
| Archive 和 Package | 壓縮檔、安裝程式、磁碟映像檔、App、二進位檔 |
| Media、Design、Ebook、Diagram | 同名的各個類別 |
| Folder | 檔案夾的內容 |
| 縮覽圖 | 文字、程式碼、Markdown、3D 列印等檔案的 Finder 圖像 |

列表會隨著每個[版本](/docs/file-types/)增加。

## 關閉某個類別

在同一個列表中關閉它的項目。Finder 會恢復使用 macOS 為這些檔案提供的預覽，或一般圖像。你也可以在 App 的[設定](/docs/settings/)中關閉類別。

## 列表中沒有 {app} 時

- 確認 {app} 在**應用程式**檔案夾中，並打開一次。
- 打開終端機，執行 `qlmanage -r`，然後再看一次。
- 還是沒有？請參閱[疑難排解](/docs/troubleshooting/)。
