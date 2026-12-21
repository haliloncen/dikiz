---
title: 支持的文件类型
description: "{app} 能预览的每种文件类型，及其扩展名和带来它的版本。"
section: files
order: 1
---

**1.0** 表示第一个版本能预览的文件类型，**以后** 表示之后计划支持的类型。按 <kbd>⌘</kbd><kbd>F</kbd> 在本页查找扩展名，或按 <kbd>/</kbd> 搜索全部文档。

## Markdown 和文稿

<div data-types="markdown"></div>

## 代码和配置

<div data-types="code"></div>

## 3D 打印和 CAD

<div data-types="3d-printing"></div>

## 归档、应用和软件包

<div data-types="archives"></div>

## 数据和表格

<div data-types="data"></div>

## 媒体和设计

<div data-types="media"></div>

## 电子书和漫画

<div data-types="books"></div>

## 图表

<div data-types="diagrams"></div>

## 文本、文件夹及其他

<div data-types="text"></div>

## {app} 留给 macOS 处理的文件

macOS 本来就能很好地显示这些文件，所以 {app} 不会去请求它们：PNG、JPEG、HEIC、WebP 和 GIF 等照片和图像；PDF 和 HTML；Office 和 iWork 文稿；MP3、AAC 和 WAV 音频；MP4 和 MOV 视频；TTF 和 OTF 字体；USDZ 模型。

## macOS 自己保留的类型

对于少数类型，macOS 有自己的预览：Markdown、JSON、XML、属性列表和纯文本，以及 STL、OBJ 和 PLY 模型。{app} 也会请求这些类型，但访达使用哪个预览由 macOS 决定。应用的诊断功能会显示是哪一个做出了响应；请参阅[设置](/docs/settings/)。

> [!NOTE]
> macOS 将 `.ts` 文件归为 MPEG 视频类型。{app} 会查看文件内容并将 TypeScript 预览为代码，但访达中这些文件的缩略图仍是视频图标。
