---
title: Atualizações
description: Como o {app} se mantém atualizado, como procurar você mesmo e o que muda com o Homebrew.
section: app
order: 3
---

## Atualizações automáticas

Enquanto o {app} está aberto, ele procura uma versão nova uma vez por dia. As extensões funcionam sem o app, então talvez você o abra pouco: a busca acontece na próxima vez que abrir. Uma versão nova é baixada em segundo plano e instalada quando você sai do {app}. As extensões fazem parte do app e são atualizadas com ele, e o {app} atualiza o Quick Look uma vez depois de cada atualização.

Toda atualização é assinada. O {app} confere a assinatura antes de descompactar qualquer coisa e recusa uma atualização que não bata. A lista de versões vem de `dikiz.halil.works`, e a atualização em si, das [versões do projeto no GitHub](https://github.com/haliloncen/dikiz/releases).

## Procurar você mesmo

Abra o {app} e clique em **Procurar agora**, em **Atualizações**, na seção Sobre, ou escolha **Procurar Atualizações…** no menu {app}. A janela de atualização diz que o {app} está em dia, ou mostra a versão nova com as mudanças e oferece instalá-la. A seção Sobre também diz quando o {app} procurou pela última vez.

## Desligar as buscas

Desligue **Procurar atualizações automaticamente** na seção Sobre. O {app} não pergunta mais nada até você clicar em **Procurar agora**. Nada mais no {app} usa a rede, e as pré-visualizações e miniaturas nunca usam; veja [Privacidade e segurança](/docs/privacy-security/).

## Homebrew

Se você instalou o {app} com o Homebrew, ele mesmo assim se atualiza sozinho como descrito aqui. Por isso o `brew upgrade` o deixa de lado; para atualizar também pelo Homebrew, adicione `--greedy`:

```sh
brew upgrade --cask --greedy {tap}
```

Os dois caminhos instalam o mesmo app assinado.
