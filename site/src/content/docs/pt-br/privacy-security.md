---
title: Privacidade e segurança
description: O que o {app} lê, o que ele nunca faz e como mantém segredos longe da vista.
section: app
order: 2
---

O Quick Look abre arquivos que você ainda não abriu, às vezes arquivos que você acabou de baixar. O {app} foi feito para que olhar um arquivo seja sempre seguro.

## A rede: só a busca por atualizações

As extensões do {app} rodam no sandbox da Apple e nunca carregam nada da internet: Mermaid, fórmulas e diagramas são desenhados por código que vem dentro do app. Três extensões (Markdown, Diagram e Media) têm a permissão de rede de saída da Apple só porque o WebKit, que desenha as páginas delas, não consegue iniciar seus processos auxiliares sem ela. Toda requisição dessas páginas é bloqueada por uma lista de regras de conteúdo e por uma Content-Security-Policy, então nada é buscado.

O app em si faz um só tipo de requisição: uma vez por dia, enquanto está aberto, ele pergunta a `dikiz.halil.works` se há uma versão nova e baixa a atualização das versões do projeto no GitHub. Como toda busca por atualizações, a requisição diz ao servidor a versão do {app} e a do macOS, e nada sobre seus arquivos. Você pode desligar a busca; veja [Atualizações](/docs/updates/). O {app} não tem análises e não envia mais nada para lugar nenhum.

## Nada em um arquivo é executado

- Scripts em arquivos Markdown, HTML e SVG não rodam; só roda o código de desenho do próprio {app}.
- Arquivos XML não carregam definições nem entidades externas.
- Arquivos compactados são lidos, nunca descompactados no disco, e nada dentro deles é aberto por outro app.
- Binários são lidos como dados: as arquiteturas e bibliotecas são listadas, mas nenhum código é carregado.

## Arquivos secretos nunca são mostrados

Antes de mostrar qualquer texto, o {app} verifica se o arquivo guarda um segredo, pelo conteúdo e pelo nome:

- chaves privadas (chaves PEM, OpenSSH e PuTTY) e arquivos com nomes como `id_rsa` ou `id_ed25519`;
- arquivos `kubeconfig` com chaves de cliente ou tokens;
- credenciais da AWS e arquivos `.netrc`, `.pgpass` e `.htpasswd`;
- arquivos `.key`, `.p8`, `.p12` e `.pem` que contêm uma chave privada.

Para esses arquivos, a pré-visualização mostra só um cartão dizendo que o conteúdo não é exibido, e nenhuma miniatura é desenhada. Isso não pode ser desativado.

A verificação cobre tudo o que uma pré-visualização mostra, não só o começo do arquivo: o fim de um log longo, um arquivo dentro de um arquivo compactado, as partes decodificadas de um arquivo web ou de um notebook e o texto de um diagrama.

## Valores ocultos

- Arquivos `.env` e modelos como `.env.example` mostram as chaves, com os valores ocultos até você clicar em **Mostrar valores**. Você pode mudar isso em [Ajustes](/docs/settings/).
- Cookies em arquivos HAR, senhas em perfis de configuração e chaves em arquivos de VPN também ficam ocultos.
- Manifestos de Secret do Kubernetes e arquivos com nomes como `secrets.yaml` mostram as chaves com todos os valores ocultos; valores de senhas, tokens e chaves de API em outros arquivos YAML, JSON, TOML e INI ficam ocultos do mesmo jeito. **Mostrar valores** os revela.
- Em todos os outros arquivos de texto, de código e de configuração, incluindo os de inicialização do shell como `.zshrc`, listas de propriedades, Markdown e arquivos dentro de arquivos compactados, formatos de token conhecidos (como tokens do GitHub, Slack e Stripe e chaves de acesso da AWS), senhas em URLs e os valores de variáveis com nome de senha ou token ficam sempre ocultos, seja qual for o ajuste. Numa pré-visualização de código, **Mostrar valores** revela os valores só naquela olhada.

## Onde o macOS mostra o arquivo

Alguns tipos ficam com as extensões da própria Apple: o macOS mantém as pré-visualizações de `.txt`, `.csv` e `.svg`, e muitas vezes as miniaturas de `.py`, `.md`, `.json` e `.log` (veja [Miniaturas do Finder](/docs/thumbnails/)). O que a Apple mostra fica fora da proteção do {app}: uma chave privada em um arquivo assim pode aparecer na pré-visualização ou no ícone dele, e a pré-visualização de SVG da Apple pode carregar imagens e estilos da internet.

## Arquivos compactados que tentam truques

As pré-visualizações de arquivos compactados avisam sobre entradas com `../` ou caminhos absolutos, nomes com caracteres da direita para a esquerda e arquivos que cresceriam muito além do seu tamanho ao serem descompactados. Arquivos dentro de arquivos são abertos no máximo em dois níveis, e toda listagem tem um limite de tempo, de entradas e de bytes.

## Logs

O {app} escreve no log do sistema só o que ajuda a achar uma falha, como quanto tempo uma pré-visualização levou. Caminhos e conteúdos de arquivos são marcados como privados, então não aparecem nos logs que você compartilha.
