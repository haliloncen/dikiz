---
title: Miniaturas do Finder
description: Ícones do Finder legíveis para texto, código, Markdown, impressões 3D e mais.
section: files
order: 2
---

O Finder desenha um ícone para cada arquivo. Com o {app}, os ícones dos arquivos que ele conhece mostram o que há dentro, para você distingui-los sem abri-los.

![Ícones do Finder de arquivos Markdown, de código e G-code desenhados pelo {app}](/shots/finder-thumbnails.webp "Miniaturas em uma janela do Finder")

## O que ganha miniatura

- **Texto, código, configuração e Markdown:** as primeiras linhas coloridas sobre um cartão claro, com a extensão como etiqueta. O Markdown mostra o título e os primeiros parágrafos; o frontmatter ganha uma linha própria.
- **Arquivos sem extensão:** Dockerfile, LICENSE, dotfiles e scripts ganham o mesmo cartão quando contêm texto. Arquivos binários mantêm o ícone de sempre.
- **Impressão 3D:** um projeto 3MF mostra a imagem da sua placa, o G-code o seu caminho e o STL o seu modelo.
- **Arquivos compactados, pacotes e mídia:** imagens salvas dentro do arquivo, como o ícone de um app ou a capa de um álbum.
- **Segredos:** chaves privadas e arquivos de credenciais nunca são desenhados; mantêm o ícone simples. Secrets do Kubernetes, arquivos `secrets.yaml` e valores de senhas ou tokens em arquivos YAML, JSON e TOML são desenhados só com as chaves.

## Quando o macOS desenha o ícone

O macOS continua desenhando alguns tipos por conta própria, muitas vezes `.py`, `.md`, `.json`, `.log`, `.txt` e `.csv`, principalmente arquivos que ele já tinha desenhado antes de o {app} ser instalado; encerrar a sessão e entrar de novo pode mudar isso. Esses ícones são da Apple: mostram o arquivo como ele é, inclusive uma chave privada, e sem a correção do {app} para texto em turco. A proteção de segredos do {app} cobre só os ícones e as pré-visualizações que o {app} desenha. A seção **Diagnóstico** do app mostra para qual extensão vai cada tipo.

## Por que as miniaturas são sempre claras

O Finder não diz a uma extensão se o seu Mac está no modo claro ou escuro, e guarda as miniaturas que desenhou. Por isso as miniaturas são um cartão claro e neutro, como as da Apple, e não mudam com os ajustes do {app}.

## Desenhe as miniaturas de novo

O Finder guarda as miniaturas até um arquivo mudar. Para que todas sejam desenhadas de novo, por exemplo depois de atualizar o {app}, execute isto no Terminal:

```sh
qlmanage -r cache
```

Depois, reabra o Finder: mantenha <kbd>⌥</kbd> pressionada, clique no Finder no Dock com a tecla Control pressionada e escolha **Reabrir**.

## Desative as miniaturas

Desative os itens de miniatura do {app} nos Ajustes do Sistema, como explicado em [Ative as extensões](/docs/enable-extensions/). O Finder volta aos próprios ícones.
