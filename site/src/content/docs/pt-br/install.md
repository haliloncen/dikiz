---
title: "Instale o {app}"
description: Baixe o app, mova-o para Aplicativos e abra-o uma vez.
section: start
order: 1
---

## Do que você precisa

- Um Mac com Apple Silicon e macOS {macos} ou posterior.
- Alguns minutos para [ativar as extensões](/docs/enable-extensions/) depois da primeira abertura.

## Baixe a imagem de disco

1. Baixe a imagem de disco (DMG) na [página inicial](/#install). Todas as versões, com seus checksums, também estão na [página de versões no GitHub](https://github.com/haliloncen/dikiz/releases).
2. Abra-a e arraste o {app} para a pasta **Aplicativos**.
3. Ejete a imagem de disco.

A Apple verificou e notarizou o {app}, que traz uma assinatura de Developer ID; por isso o Gatekeeper deixa que ele abra sem avisos.

## Ou instale com o Homebrew

```sh
brew install --cask {tap}
```

O {app} se atualiza sozinho, então o `brew upgrade` o deixa de lado, a menos que você adicione `--greedy`. Veja [Atualizações](/docs/updates/).

## Abra uma vez

Abra o {app} pela pasta Aplicativos. O macOS registra as extensões do Quick Look na primeira vez que o app abre; não é preciso deixá-lo aberto. É no app que você muda os ajustes e vê qual pré-visualização responde por cada arquivo.

Depois, [ative as extensões](/docs/enable-extensions/) nos Ajustes do Sistema.

> [!TIP]
> Mantenha o {app} em Aplicativos. O macOS procura extensões do Quick Look nos apps que registrou; se você mover o app, abra-o mais uma vez no novo lugar.
