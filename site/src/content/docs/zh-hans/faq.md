---
title: 问题与解答
description: 价格、支持的 Mac、Apple 自带的预览、其他快速查看应用，以及名字。
section: help
order: 2
---

## {app} 要付费吗？

不需要。{app} 是基于 [Apache 2.0](https://github.com/haliloncen/dikiz/blob/main/LICENSE) 许可证的免费开源软件。请参阅[关于](/about/)。

## 可以在哪些 Mac 上运行？

任何配备 Apple 芯片、装有 macOS {macos} 或更高版本的 Mac。从 macOS 15 开始，旧式快速查看插件（`.qlgenerator`）不再加载；{app} 基于取代它们的新式快速查看扩展构建。

## 在哪里获取？

从[首页](/#install)下载磁盘映像，或用 Homebrew 安装。[安装 {app}](/docs/install/) 介绍了这两种方式。之后 {app} 会自己保持最新；见[更新](/docs/updates/)。

## 它会取代 Apple 的预览吗？

只在它做得更好的地方。照片、PDF、Office 文稿和视频等 macOS 本来就能很好显示的文件，它都不会去碰。对于 Markdown、JSON、纯文本和其他少数类型，macOS 有自己的预览；{app} 也会请求它们，访达使用哪一个由 macOS 决定。请参阅[支持的文件类型](/docs/file-types/)。

## 它能和其他快速查看应用一起用吗？

能，但当两个应用都想处理同一类型时，macOS 会挑选其中一个。在系统设置中关闭你不想要的扩展；请参阅[故障排除](/docs/troubleshooting/)。

## 它会读取我的文件或发送什么吗？

它只为了绘制预览而读取文件，而且是在 Apple 沙盒中进行，预览从不从网络加载任何内容。应用本身只检查更新，而且你可以关闭它。它不收集任何信息。见[隐私与安全](/docs/privacy-security/)。

## 它能编辑文件吗？

不能。快速查看只显示文件；{app} 从不更改它们。

## 我的 Mac 是深色外观，为什么缩略图是浅色的？

访达不会告诉扩展它处于哪种外观，而且会保留已经绘制的缩略图，所以缩略图是一张中性的浅色卡片。预览则会跟随 Mac 的外观。请参阅[访达缩略图](/docs/thumbnails/)。

## 我可以申请支持某种文件类型吗？

可以：在 [GitHub](https://github.com/haliloncen/dikiz/issues) 上提交 issue。[支持的文件类型](/docs/file-types/)页面列出了 {app} 现在能预览的内容以及以后的计划。

## 这个名字是什么意思？

*{app}* 在土耳其语中意为“透过缝隙快速瞄一眼”，这正是快速查看的用途。
