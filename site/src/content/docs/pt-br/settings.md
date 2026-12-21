---
title: Ajustes
description: A janela de ajustes do {app}, seção por seção, e onde suas escolhas ficam guardadas.
section: app
order: 1
---

Abra o {app} pela pasta Aplicativos para mudar os ajustes. A janela tem cinco seções na barra lateral, e <kbd>⌘</kbd><kbd>1</kbd> a <kbd>⌘</kbd><kbd>5</kbd> pulam entre elas. Uma mudança vale na hora: as extensões leem os ajustes toda vez que desenham, então a próxima pré-visualização que você abrir já segue. O app não precisa ficar aberto.

## Geral

![A seção Geral da janela de ajustes do {app}](/shots/settings-general.webp "Geral")

- **Tema:** **Automático** segue a aparência do seu Mac; **Claro** e **Escuro** mantêm as pré-visualizações numa só aparência. As miniaturas são sempre claras.
- **Tamanho do código:** o tamanho do texto nas pré-visualizações de código, de 9 a 24 pontos.
- **Mostrar números de linha** nas pré-visualizações de código.
- **Ocultar valores em arquivos .env:** ligado no início; veja [Privacidade e segurança](/docs/privacy-security/).
- **Miniaturas para arquivos de texto simples e desconhecidos:** ícones do Finder para dotfiles e outros arquivos de texto sem um tipo conhecido.
- **Abrir Itens de Início e Extensões…** abre a lista do Quick Look nos Ajustes do Sistema, onde você [ativa as extensões](/docs/enable-extensions/).
- **Mostrar a barra do {app} abaixo das pré-visualizações:** ligado no início. Uma linha fina abaixo de cada pré-visualização com o ícone e o nome do {app} e o tipo e o tamanho do arquivo, para você saber que foi o {app} que a desenhou. Ela não aparece em pré-visualizações pequenas, como a visualização em colunas do Finder, e nunca nas miniaturas.
- **Atualizar Visualização Rápida** reinicia o agente de miniaturas do Finder e limpa o cache dele, para que os tipos de arquivo que o macOS desenhava antes da instalação do {app} passem para o {app}. O {app} faz isso sozinho uma vez depois de cada instalação e atualização.
- **Pré-visualizar arquivos STL, OBJ e PLY com o {app}:** ligado no início. Desliga a pré-visualização 3D da Apple para a sua conta de usuário, para que o {app} mostre esses modelos. Desligue para devolvê-los à Apple, e também antes de apagar o {app}: veja [Desinstale o {app}](/docs/uninstall/).
- **Restaurar Padrões** volta cada ajuste ao estado inicial.

## Famílias

![A seção Famílias, com um botão para cada família de arquivos](/shots/settings-families.webp "Famílias")

Cada família de arquivos tem um botão, com os tipos de arquivo que ela cobre e se desenha pré-visualizações, miniaturas ou as duas coisas. Uma família desligada recusa os arquivos dela, e o Finder mostra a pré-visualização que o macOS tem para eles, ou o ícone simples. **Ativar Tudo** e **Desativar Tudo** mudam todas as famílias de uma vez.

Para deixar um tipo com outro app, desative a extensão do {app} nos Ajustes do Sistema; veja [Ative as extensões](/docs/enable-extensions/).

## Testar um Arquivo

![Testar um Arquivo com um arquivo GDScript, as miniaturas e os tempos](/shots/settings-try-file.webp "Testar um Arquivo")

Solte um arquivo em qualquer parte da janela ou clique em **Escolher Arquivo…**. O {app} o desenha com o mesmo código das extensões e mostra:

- a pré-visualização, na aparência que você escolher acima dela: a dos ajustes, clara ou escura;
- a miniatura nos tamanhos do Finder, com a etiqueta;
- um aviso quando o Finder faria outra coisa, como mostrar a pré-visualização da Apple;
- em **Detalhes**, o tipo do arquivo, as extensões que responderiam e quanto tempo o desenho levou.

Nada é registrado nem guardado em cache, então testar um arquivo não muda nada no Finder.

## Diagnóstico

![O Diagnóstico mostra qual extensão responde por cada tipo](/shots/settings-diagnostics.webp "Diagnóstico")

Não dá para perguntar ao macOS qual extensão o Quick Look usa para um arquivo, então o Diagnóstico prevê isso a partir das extensões instaladas e das regras da Apple. Digite extensões, nomes de arquivo ou tipos como `net.daringfireball.markdown` no campo de busca, ou clique em **Todos os Tipos do Catálogo**. Para cada um você vê:

- o tipo que o macOS dá a ele;
- qual pré-visualização e qual miniatura respondem, as do {app} ou as de outro app, e por quê;
- outros apps cujas extensões querem o mesmo tipo.

**Copiar Relatório** copia o resultado como texto, para um relato de bug. **Extensões da Visualização Rápida instaladas** lista todas as extensões do seu Mac, quem as fez, se estão ligadas e quantos tipos reivindicam.

## Sobre

![A seção Sobre, com a versão, o grupo Atualizações e o software de terceiros](/shots/settings-about.webp "Sobre")

A versão do {app}, o grupo **Atualizações** e o software de terceiros que ele usa, cada um com a sua licença.

- **Procurar atualizações automaticamente** e **Procurar agora:** veja [Atualizações](/docs/updates/).

## O que você não pode desativar

Senhas, tokens e chaves em arquivos de texto, de código e de configuração, como os de inicialização do shell (`.zshrc`), perfis de configuração e URLs, são sempre mascarados, com a opção ligada ou desligada. Numa pré-visualização de código, **Mostrar valores** revela os valores só naquela olhada.

Chaves privadas e arquivos de credenciais nunca são mostrados nem desenhados. Nenhum ajuste muda isso; veja [Privacidade e segurança](/docs/privacy-security/).

## Onde os ajustes ficam

No contêiner do grupo de apps `~/Library/Group Containers/{group}/`. As extensões leem os ajustes toda vez que desenham, então uma mudança vale para a próxima pré-visualização que você abrir.
