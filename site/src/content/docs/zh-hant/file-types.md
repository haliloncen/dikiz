---
title: 支援的檔案類型
description: "{app} 能預覽的每種檔案類型，及其副檔名和帶來它的版本。"
section: files
order: 1
---

**1.0** 表示第一個版本能預覽的檔案類型，**之後** 表示之後計畫支援的類型。按 <kbd>⌘</kbd><kbd>F</kbd> 在本頁尋找副檔名，或按 <kbd>/</kbd> 搜尋全部文件。

## Markdown 和文件

<div data-types="markdown"></div>

## 程式碼和設定檔

<div data-types="code"></div>

## 3D 列印和 CAD

<div data-types="3d-printing"></div>

## 壓縮檔、App 和套件

<div data-types="archives"></div>

## 資料和表格

<div data-types="data"></div>

## 媒體和設計

<div data-types="media"></div>

## 電子書和漫畫

<div data-types="books"></div>

## 圖表

<div data-types="diagrams"></div>

## 文字、檔案夾及其他

<div data-types="text"></div>

## {app} 留給 macOS 處理的檔案

macOS 本來就能好好顯示這些檔案，所以 {app} 不會去要求它們：PNG、JPEG、HEIC、WebP 和 GIF 等照片和影像；PDF 和 HTML；Office 和 iWork 文件；MP3、AAC 和 WAV 音訊；MP4 和 MOV 影片；TTF 和 OTF 字體；USDZ 模型。

## macOS 自己保留的類型

對於少數類型，macOS 有自己的預覽：Markdown、JSON、XML、屬性列表和純文字，以及 STL、OBJ 和 PLY 模型。{app} 也會要求這些類型，但 Finder 使用哪個預覽由 macOS 決定。App 的診斷功能會顯示是哪一個做出了回應；請參閱[設定](/docs/settings/)。

> [!NOTE]
> macOS 將 `.ts` 檔案歸為 MPEG 影片類型。{app} 會查看檔案內容並將 TypeScript 預覽為程式碼，但 Finder 中這些檔案的縮覽圖仍是影片圖像。
