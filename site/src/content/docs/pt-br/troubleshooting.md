---
title: Solução de problemas
description: O que fazer quando uma pré-visualização não aparece, aparece errada ou vem de outro app.
section: help
order: 1
---

## Um arquivo não mostra pré-visualização, ou mostra uma simples

Siga esta lista de cima para baixo; a maioria dos problemas acaba no primeiro ou no segundo passo.

1. **A extensão está desativada.** Abra Ajustes do Sistema › Geral › Itens de Início e Extensões › Quick Look e confira se o item do {app} para essa família está ativado. Veja [Ative as extensões](/docs/enable-extensions/).
2. **A família está desativada no app.** Abra o {app} e confira o botão dela em [Ajustes](/docs/settings/).
3. **O Quick Look ainda não percebeu.** Clique em **Atualizar Visualização Rápida** na seção Geral do {app}, ou recarregue a lista de extensões do Quick Look e as miniaturas no Terminal:

   ```sh
   qlmanage -r
   qlmanage -r cache
   ```

   Depois, reabra o Finder: mantenha <kbd>⌥</kbd> pressionada, clique no Finder no Dock com a tecla Control pressionada e escolha **Reabrir**.
4. **O {app} não está onde o macOS espera.** Verifique se ele está em **Aplicativos** e abra-o uma vez.
5. **Outra pré-visualização responde.** A seção Diagnóstico do app mostra qual extensão responde pelo arquivo; veja abaixo.

## Aparece a pré-visualização de outro app

Quando dois apps têm uma extensão para o mesmo tipo, o macOS escolhe uma. Em Ajustes do Sistema › Geral › Itens de Início e Extensões › Quick Look, desative as extensões do outro app para os tipos que você quer que o {app} mostre e depois execute `qlmanage -r`.

## Markdown, JSON ou texto simples ainda parecem a pré-visualização da Apple

O macOS tem pré-visualizações próprias para Markdown, JSON, XML, listas de propriedades e texto simples. O {app} pede esses tipos, mas é o macOS que decide qual pré-visualização vence, e isso pode mudar de uma versão do macOS para outra. A seção Diagnóstico do {app} diz qual responde. Modelos STL, OBJ e PLY vão para o {app} enquanto **Pré-visualizar arquivos STL, OBJ e PLY com o {app}** estiver ligado em Geral.

## Arquivos `.ts` mostram um ícone de vídeo

O macOS dá aos arquivos `.ts` o tipo de vídeo MPEG, porque a mesma extensão é usada para fluxos de vídeo. O {app} olha dentro e pré-visualiza TypeScript como código quando você pressiona <kbd>Espaço</kbd>, mas a miniatura do Finder continua sendo o ícone de vídeo. Arquivos `.mts` e `.cts` funcionam do mesmo jeito.

## Uma miniatura está desatualizada

O Finder guarda as miniaturas que desenhou. Execute `qlmanage -r cache` e reabra o Finder; veja [Miniaturas do Finder](/docs/thumbnails/).

## Um arquivo grande mostra só o começo

É o limite para arquivos grandes, e a nota no topo diz quanto é mostrado. Para ver tudo, abra o arquivo num app.

## Um arquivo diz que o conteúdo não é exibido

O {app} reconheceu uma chave privada ou um arquivo de credenciais e o mantém longe da vista de propósito. Veja [Privacidade e segurança](/docs/privacy-security/).

## Verifique pelo Terminal

Para ver uma pré-visualização sem o Finder, execute:

```sh
qlmanage -p ~/Desktop/notes.md
```

Feche a janela com <kbd>Esc</kbd>. Para listar as extensões de pré-visualização do {app} como o macOS as vê:

```sh
pluginkit -m -p com.apple.quicklook.preview | grep {bundle}
```

Um `+` antes de um nome significa que você a ativou, e um `-`, que você a desativou.
