---
title: Perguntas e respostas
description: Preço, Macs, as pré-visualizações da Apple, outros apps de Quick Look e o nome.
section: help
order: 2
---

## O {app} custa alguma coisa?

Não. O {app} é gratuito e de código aberto, sob a licença [Apache 2.0](https://github.com/haliloncen/dikiz/blob/main/LICENSE). Veja [Sobre](/about/).

## Em quais Macs ele funciona?

Em qualquer Mac com Apple Silicon e macOS {macos} ou posterior. Desde o macOS 15 os antigos plug-ins do Quick Look (`.qlgenerator`) não carregam mais; o {app} é feito sobre as extensões do Quick Look mais novas que os substituíram.

## Onde eu consigo?

Baixe a imagem de disco na [página inicial](/#install) ou instale com o Homebrew. [Instale o {app}](/docs/install/) guia você pelos dois jeitos. Depois disso, o {app} se mantém atualizado sozinho; veja [Atualizações](/docs/updates/).

## Ele substitui as pré-visualizações da Apple?

Só onde faz melhor. Arquivos que o macOS já mostra bem, como fotos, PDFs, documentos do Office e vídeos, ficam como estão. Para Markdown, JSON, texto simples e alguns outros tipos, o macOS tem pré-visualização própria; o {app} também os pede, e o macOS decide qual o Finder usa. Veja [Tipos de arquivo compatíveis](/docs/file-types/).

## Ele funciona com outros apps de Quick Look?

Sim, mas quando dois apps querem o mesmo tipo, o macOS escolhe um. Desative nos Ajustes do Sistema as extensões que você não quer; veja [Solução de problemas](/docs/troubleshooting/).

## Ele lê meus arquivos ou envia alguma coisa?

Ele só lê um arquivo para desenhar a pré-visualização, dentro do sandbox da Apple, e as pré-visualizações nunca carregam nada da rede. O app em si só procura atualizações, e você pode desligar isso. Ele não coleta nada. Veja [Privacidade e segurança](/docs/privacy-security/).

## Ele edita arquivos?

Não. O Quick Look só mostra arquivos; o {app} nunca os altera.

## Por que uma miniatura é clara quando meu Mac está escuro?

O Finder não diz às extensões qual aparência está usando, e guarda as miniaturas que desenhou, então as miniaturas são um cartão claro e neutro. Já as pré-visualizações seguem a aparência do seu Mac. Veja [Miniaturas do Finder](/docs/thumbnails/).

## Posso pedir um tipo de arquivo?

Sim: abra uma issue no [GitHub](https://github.com/haliloncen/dikiz/issues). A página [Tipos de arquivo compatíveis](/docs/file-types/) mostra o que o {app} pré-visualiza agora e o que está planejado para depois.

## O que o nome quer dizer?

*{app}* significa, em turco, uma olhada rápida por uma fresta, que é exatamente para isso que serve o Quick Look.
