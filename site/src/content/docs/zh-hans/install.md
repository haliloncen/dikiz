---
title: "安装 {app}"
description: 下载应用，将其移到“应用程序”文件夹，然后打开一次。
section: start
order: 1
---

## 你需要什么

- 一台配备 Apple 芯片、装有 macOS {macos} 或更高版本的 Mac。
- 首次启动后，花几分钟[打开扩展](/docs/enable-extensions/)。

## 下载磁盘映像

1. 从[首页](/#install)下载磁盘映像（DMG）。所有版本及其校验和也在 [GitHub 的发布页面](https://github.com/haliloncen/dikiz/releases)上。
2. 打开它，将 {app} 拖到**应用程序**文件夹。
3. 推出磁盘映像。

Apple 已检查并公证了 {app}，它也带有 Developer ID 签名，所以 Gatekeeper 会直接放行，不显示警告。

## 或者用 Homebrew 安装

```sh
brew install --cask {tap}
```

{app} 会自己更新，所以除非加上 `--greedy`，否则 `brew upgrade` 会跳过它。见[更新](/docs/updates/)。

## 打开一次

从“应用程序”文件夹打开 {app}。macOS 会在应用第一次打开时注册它的快速查看扩展；你不需要让它一直运行。你可以在应用中更改设置，并查看哪个预览在响应哪个文件。

然后在系统设置中[打开扩展](/docs/enable-extensions/)。

> [!TIP]
> 请把 {app} 保留在“应用程序”文件夹中。macOS 会在它已注册的应用中查找快速查看扩展；如果你移动了应用，请从新位置再打开一次。
