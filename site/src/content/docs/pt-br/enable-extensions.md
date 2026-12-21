---
title: Ative as extensões
description: Deixe o macOS usar as pré-visualizações e miniaturas do {app}, nos Ajustes do Sistema.
section: start
order: 2
---

O macOS só roda as extensões do Quick Look de um app depois que você as ativa. O {app} tem uma extensão de pré-visualização para cada família de arquivos e algumas para miniaturas, para você manter exatamente as que quiser.

## Ative-as

1. Abra os **Ajustes do Sistema**.
2. Escolha **Geral** e depois **Itens de Início e Extensões**.
3. Role até **Extensões**. Se a lista estiver ordenada por app, escolha **Por Categoria**.
4. Clique no botão de informações <kbd>ⓘ</kbd> ao lado de **Quick Look**.
5. Ative os itens do {app} que você quiser e clique em **OK**.

O app {app} tem um botão **Abrir Itens de Início e Extensões** que leva você direto ao passo 3.

Agora selecione um arquivo no Finder, por exemplo uma nota em Markdown ou um projeto 3MF, e pressione <kbd>Espaço</kbd>.

## Quais itens existem

| Item | O que ele pré-visualiza |
|---|---|
| Markdown | Markdown, MDX, R Markdown, Quarto, notebooks Jupyter, Mermaid |
| Code | Código-fonte, configuração, logs, diffs, dotfiles, arquivos `.env`, JSON |
| Plain | Arquivos sem extensão e arquivos que nenhum outro item assume |
| 3D Print | 3MF, G-code, STL, OBJ, PLY, glTF |
| Data | CSV e TSV, listas de propriedades, arquivos de localização, SQLite, HAR |
| Archive and Package | Arquivos compactados, instaladores, imagens de disco, apps, binários |
| Media, Design, Ebook, Diagram | As famílias com esses nomes |
| Folder | O conteúdo das pastas |
| Thumbnails | Ícones do Finder para texto, código, Markdown, impressões 3D e mais |

A lista exata cresce a cada [versão](/docs/file-types/).

## Desative uma família

Desative o item dela na mesma lista. O Finder volta à pré-visualização que o macOS tem para esses arquivos, ou ao ícone simples. Você também pode desativar famílias dentro do app, em [Ajustes](/docs/settings/).

## Quando o {app} não está na lista

- Confira se o {app} está na pasta **Aplicativos** e abra-o uma vez.
- Abra o Terminal, execute `qlmanage -r` e olhe de novo.
- Ainda não aparece? Veja [Solução de problemas](/docs/troubleshooting/).
