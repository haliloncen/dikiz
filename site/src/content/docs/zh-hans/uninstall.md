---
title: "卸载 {app}"
description: 移除应用、它的设置和缩略图，让访达恢复使用自己的预览。
section: help
order: 3
---

## 移除应用

1. 打开 {app}，在“通用”中关闭**使用 {app} 预览 STL、OBJ 和 PLY 文件**。Apple 自带的 3D 预览会恢复；否则即使删除了应用，macOS 也会让它保持关闭。
2. 如果 {app} 正在运行，请退出它。
3. 将 {app} 从**应用程序**移到废纸篓。
4. 在终端中重新载入快速查看及其缩略图：

   ```sh
   qlmanage -r
   qlmanage -r cache
   ```

5. 重新开启访达：按住 <kbd>⌥</kbd>，按住 Control 键点按程序坞中的访达，然后选择**重新开启**。

访达会恢复使用 macOS 为这些文件提供的预览和图标。如果你是用 Homebrew 安装的，请运行 `brew uninstall --cask {tap}`，代替第 2 步和第 3 步。

> [!WARNING]
> 如果已经删除了 {app}，而 STL、OBJ 或 PLY 文件没有 3D 预览，请在终端中运行 `pluginkit -e default -i com.apple.HydraQLPreviewExtension`，重新打开 Apple 的预览。

## 移除设置

设置保存在 App Group 容器中。如果也要移除它们，请在移除应用后把这个文件夹移到废纸篓：

```text
~/Library/Group Containers/{group}
```

在访达中，选取**前往 › 前往文件夹**（<kbd>⇧</kbd><kbd>⌘</kbd><kbd>G</kbd>），粘贴路径，然后把文件夹移到废纸篓。使用 Homebrew 时，`brew uninstall --zap --cask {tap}` 会连同设置和缓存一起移除应用。

> [!TIP]
> 如果只是想暂时不用 {app} 而不移除它，请在“系统设置 › 通用 › 登录项与扩展 › 快速查看”中关闭它的各项。
