---
title: Finder 縮覽圖
description: 文字、程式碼、Markdown、3D 列印等檔案的 Finder 圖像，一看就懂。
section: files
order: 2
---

Finder 會為每個檔案繪製一個圖像。有了 {app}，它認得的檔案的圖像會顯示裡面的內容，你不必打開就能分辨它們。

![由 {app} 繪製的 Markdown、程式碼和 G-code 檔案的 Finder 圖像](/shots/finder-thumbnails.webp "Finder 視窗中的縮覽圖")

## 哪些檔案有縮覽圖

- **文字、程式碼、設定檔和 Markdown**：淺色卡片上以彩色顯示開頭幾行，並以副檔名作為標記。Markdown 顯示標題和開頭幾段；前置資料單獨佔一行。
- **沒有副檔名的檔案**：Dockerfile、LICENSE、點檔案和腳本，只要內容是文字，就會得到同樣的卡片。二進位檔保留原來的圖像。
- **3D 列印**：3MF 專案顯示列印板的圖片，G-code 顯示刀具路徑，STL 顯示模型。
- **壓縮檔、套件和媒體**：檔案中儲存的圖片，例如 App 圖像或專輯封面。
- **機密**：私鑰和憑證檔案從不繪製，保留一般圖像。Kubernetes Secret、`secrets.yaml` 檔案，以及含有密碼或權杖值的 YAML、JSON 和 TOML 檔案，只繪製它們的鍵。

## macOS 自己繪製圖像的情況

macOS 會繼續自己繪製某些類型，常見的有 `.py`、`.md`、`.json`、`.log`、`.txt` 和 `.csv`，尤其是在安裝 {app} 之前就已繪製過的檔案；登出後重新登入可能會改變這一點。這些圖像是 Apple 的：它們按原樣顯示檔案，包括其中的私鑰，也沒有 {app} 對土耳其文文字的修正。{app} 的機密保護只涵蓋 {app} 繪製的圖像和預覽。App 的**診斷**面板會顯示每種類型交給了哪個延伸功能。

## 為什麼縮覽圖永遠是淺色的

Finder 不會告訴延伸功能你的 Mac 是淺色還是深色模式，而且它會保留已經繪製的縮覽圖。所以縮覽圖和 Apple 自己的一樣，是一張中性的淺色卡片，不會隨 {app} 的設定改變。

## 重新繪製縮覽圖

在檔案改變之前，Finder 會一直保留縮覽圖。若要讓所有縮覽圖重新繪製，例如在更新 {app} 之後，請在終端機中執行：

```sh
qlmanage -r cache
```

接著重新開啟 Finder：按住 <kbd>⌥</kbd>，按住 Control 鍵並按一下 Dock 中的 Finder，然後選擇**重新開啟**。

## 關閉縮覽圖

依照[開啟延伸功能](/docs/enable-extensions/)中的說明，在系統設定中關閉 {app} 的縮覽圖項目。Finder 會恢復使用它自己的圖像。
