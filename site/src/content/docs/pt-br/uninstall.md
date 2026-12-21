---
title: "Desinstale o {app}"
description: Remova o app, os ajustes e as miniaturas, e devolva ao Finder as próprias pré-visualizações.
section: help
order: 3
---

## Remova o app

1. Abra o {app} e desligue **Pré-visualizar arquivos STL, OBJ e PLY com o {app}** em Geral. As pré-visualizações 3D da Apple voltam; senão o macOS as deixaria desligadas mesmo depois de apagar o app.
2. Encerre o {app} se ele estiver aberto.
3. Mova o {app} de **Aplicativos** para o Lixo.
4. Recarregue o Quick Look e as miniaturas no Terminal:

   ```sh
   qlmanage -r
   qlmanage -r cache
   ```

5. Reabra o Finder: mantenha <kbd>⌥</kbd> pressionada, clique no Finder no Dock com a tecla Control pressionada e escolha **Reabrir**.

O Finder volta às pré-visualizações e aos ícones que o macOS tem para esses arquivos. Se você instalou com o Homebrew, execute `brew uninstall --cask {tap}` no lugar dos passos 2 e 3.

> [!WARNING]
> Se o {app} já foi apagado e arquivos STL, OBJ ou PLY ficaram sem pré-visualização 3D, ligue de novo a da Apple no Terminal com `pluginkit -e default -i com.apple.HydraQLPreviewExtension`.

## Remova os ajustes

Os ajustes ficam no contêiner do grupo de apps. Para removê-los também, mova esta pasta para o Lixo depois que o app sair:

```text
~/Library/Group Containers/{group}
```

No Finder, escolha **Ir › Ir para a Pasta** (<kbd>⇧</kbd><kbd>⌘</kbd><kbd>G</kbd>), cole o caminho e mova a pasta para o Lixo. Com o Homebrew, `brew uninstall --zap --cask {tap}` remove o app junto com seus ajustes e caches.

> [!TIP]
> Para parar de usar o {app} por um tempo sem removê-lo, desative os itens dele em Ajustes do Sistema › Geral › Itens de Início e Extensões › Quick Look.
