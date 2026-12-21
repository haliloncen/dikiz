---
title: 問題與解答
description: 價格、支援的 Mac、Apple 內建的預覽、其他快速查看 App，以及名字。
section: help
order: 2
---

## {app} 需要付費嗎？

不需要。{app} 是採用 [Apache 2.0](https://github.com/haliloncen/dikiz/blob/main/LICENSE) 授權的免費開放原始碼軟體。請參閱[關於](/about/)。

## 可以在哪些 Mac 上執行？

任何配備 Apple 晶片、安裝 macOS {macos} 或以上版本的 Mac。從 macOS 15 開始，舊式快速查看外掛程式（`.qlgenerator`）不再載入；{app} 以取代它們的新式快速查看延伸功能打造。

## 在哪裡取得？

從[首頁](/#install)下載磁碟映像檔，或用 Homebrew 安裝。[安裝 {app}](/docs/install/) 介紹了這兩種方式。之後 {app} 會自己保持最新；見[更新](/docs/updates/)。

## 它會取代 Apple 的預覽嗎？

只在它做得更好的地方。照片、PDF、Office 文件和影片等 macOS 本來就能好好顯示的檔案，它都不會去碰。對於 Markdown、JSON、純文字和其他少數類型，macOS 有自己的預覽；{app} 也會要求它們，Finder 使用哪一個由 macOS 決定。請參閱[支援的檔案類型](/docs/file-types/)。

## 它能和其他快速查看 App 一起用嗎？

可以，但當兩個 App 都想處理同一類型時，macOS 會挑選其中一個。在系統設定中關閉你不想要的延伸功能；請參閱[疑難排解](/docs/troubleshooting/)。

## 它會讀取我的檔案或傳送任何東西嗎？

它只為了繪製預覽而讀取檔案，而且是在 Apple 沙盒中進行，預覽從不從網路載入任何內容。App 本身只檢查更新，而且你可以關閉它。它不收集任何資料。見[隱私權與安全性](/docs/privacy-security/)。

## 它能編輯檔案嗎？

不能。快速查看只顯示檔案；{app} 從不更改它們。

## 我的 Mac 是深色外觀，為什麼縮覽圖是淺色的？

Finder 不會告訴延伸功能它處於哪種外觀，而且會保留已經繪製的縮覽圖，所以縮覽圖是一張中性的淺色卡片。預覽則會跟隨 Mac 的外觀。請參閱[Finder 縮覽圖](/docs/thumbnails/)。

## 我可以要求支援某種檔案類型嗎？

可以：在 [GitHub](https://github.com/haliloncen/dikiz/issues) 上提出 issue。[支援的檔案類型](/docs/file-types/)頁面列出了 {app} 現在能預覽的內容以及之後的計畫。

## 這個名字是什麼意思？

*{app}* 在土耳其文中意為「從縫隙快速瞄一眼」，這正是快速查看的用途。
