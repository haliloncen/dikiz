---
title: 打开扩展
description: 在系统设置中允许 macOS 使用 {app} 的预览和缩略图。
section: start
order: 2
---

macOS 只有在你打开应用的快速查看扩展之后才会运行它们。{app} 为每类文件提供一个预览扩展，另有几个用于缩略图，因此你可以只保留想要的那些。

## 打开扩展

1. 打开**系统设置**。
2. 选择**通用**，然后选择**登录项与扩展**。
3. 滚动到**扩展**。如果列表按应用排序，请选择**按类别**。
4. 点按**快速查看**旁边的信息按钮 <kbd>ⓘ</kbd>。
5. 打开你想要的 {app} 项，然后点按**完成**。

{app} 应用中有一个**打开“登录项与扩展”**按钮，可以直接带你到第 3 步。

现在在访达中选择一个文件，例如一篇 Markdown 笔记或一个 3MF 项目，然后按下<kbd>空格键</kbd>。

## 有哪些项

| 项 | 预览什么 |
|---|---|
| Markdown | Markdown、MDX、R Markdown、Quarto、Jupyter 笔记本、Mermaid |
| Code | 源代码、配置、日志、差异、点文件、`.env` 文件、JSON |
| Plain | 无扩展名的文件，以及没有其他扩展认领的文件 |
| 3D Print | 3MF、G-code、STL、OBJ、PLY、glTF |
| Data | CSV 和 TSV、属性列表、本地化文件、SQLite、HAR |
| Archive 和 Package | 归档、安装器、磁盘映像、应用、二进制文件 |
| Media、Design、Ebook、Diagram | 同名的各个类别 |
| Folder | 文件夹的内容 |
| 缩略图 | 文本、代码、Markdown、3D 打印等文件的访达图标 |

列表会随着每个[版本](/docs/file-types/)增加。

## 关闭某个类别

在同一个列表中关闭它的项。访达会恢复使用 macOS 为这些文件提供的预览，或普通图标。你也可以在应用的[设置](/docs/settings/)中关闭类别。

## 列表中没有 {app} 时

- 确认 {app} 在**应用程序**文件夹中，并打开一次。
- 打开终端，运行 `qlmanage -r`，然后再看一遍。
- 还是没有？请参阅[故障排除](/docs/troubleshooting/)。
