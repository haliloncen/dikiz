---
title: "Instalar {app}"
description: Descarga la app, muévela a Aplicaciones y ábrela una vez.
section: start
order: 1
---

## Qué necesitas

- Un Mac con chip de Apple y macOS {macos} o posterior.
- Unos minutos para [activar las extensiones](/docs/enable-extensions/) después del primer arranque.

## Descargar la imagen de disco

1. Descarga la imagen de disco (DMG) desde la [página de inicio](/#install). Todas las versiones, con sus sumas de verificación, también están en la [página de versiones en GitHub](https://github.com/haliloncen/dikiz/releases).
2. Ábrela y arrastra {app} a tu carpeta **Aplicaciones**.
3. Expulsa la imagen de disco.

Apple ha revisado y notarizado {app}, que lleva una firma de Developer ID, así que Gatekeeper deja que se abra sin avisos.

## O instalar con Homebrew

```sh
brew install --cask {tap}
```

{app} se actualiza solo, así que `brew upgrade` lo deja en paz a menos que añadas `--greedy`. Consulta [Actualizaciones](/docs/updates/).

## Abrirla una vez

Abre {app} desde tu carpeta Aplicaciones. macOS registra sus extensiones de Quick Look la primera vez que se abre la app; no hace falta dejarla abierta. En la app es donde cambias los ajustes y ves qué previsualización responde para cada archivo.

Después, [activa las extensiones](/docs/enable-extensions/) en Ajustes del Sistema.

> [!TIP]
> Deja {app} en Aplicaciones. macOS busca las extensiones de Quick Look en las apps que ha registrado; si mueves la app, ábrela una vez más desde su nuevo lugar.
