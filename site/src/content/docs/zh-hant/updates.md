---
title: 更新
description: "{app} 如何保持最新、如何自己檢查更新，以及使用 Homebrew 時有什麼不同。"
section: app
order: 3
---

## 自動更新

{app} 開啟時每天檢查一次新版本。延伸功能不需要 App 就能運作，所以你可能很少打開它：這時會在你下次打開時檢查。新版本會在背景下載，並在你結束 {app} 時安裝。延伸功能是 App 的一部分，會隨 App 一起更新，{app} 在每次更新後會重新整理一次快速查看。

每個更新都有簽署。{app} 在解壓縮任何內容之前都會核對簽署，並拒絕不相符的更新。版本列表來自 `dikiz.halil.works`，更新本身來自 [GitHub 上專案的發行版本](https://github.com/haliloncen/dikiz/releases)。

## 自己檢查

打開 {app}，在「關於」的**更新**中按一下**立即檢查**，或從 {app} 選單中選擇**檢查更新⋯**。更新視窗會告訴你 {app} 已是最新，或顯示新版本及其更改並詢問是否安裝。「關於」也會顯示 {app} 上次檢查的時間。

## 關閉檢查

在「關於」中關閉**自動檢查更新**。之後在你按一下**立即檢查**之前，{app} 不會詢問任何東西。{app} 中沒有其他功能使用網路，預覽和縮覽圖也從不使用；見[隱私權與安全性](/docs/privacy-security/)。

## Homebrew

如果你用 Homebrew 安裝了 {app}，它仍會按這裡描述的方式自己更新。所以 `brew upgrade` 會略過它；如果也想透過 Homebrew 更新，請加上 `--greedy`：

```sh
brew upgrade --cask --greedy {tap}
```

兩種方式安裝的是同一個已簽署的 App。
