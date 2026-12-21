---
title: Actualizaciones
description: Cómo se mantiene {app} al día, cómo buscar actualizaciones tú mismo y qué cambia con Homebrew.
section: app
order: 3
---

## Actualizaciones automáticas

Mientras {app} está abierto, busca una versión nueva una vez al día. Las extensiones funcionan sin la app, así que quizá la abras poco: la búsqueda ocurre entonces la próxima vez que la abras. Una versión nueva se descarga en segundo plano y se instala cuando sales de {app}. Las extensiones son parte de la app y se actualizan con ella, y {app} actualiza Quick Look una vez después de cada actualización.

Cada actualización está firmada. {app} comprueba la firma antes de descomprimir nada y rechaza una actualización que no coincida. La lista de versiones viene de `dikiz.halil.works`, y la actualización en sí, de las [versiones del proyecto en GitHub](https://github.com/haliloncen/dikiz/releases).

## Buscar tú mismo

Abre {app} y haz clic en **Buscar ahora** en **Actualizaciones**, dentro de Acerca de, o elige **Buscar actualizaciones…** en el menú {app}. La ventana de actualización te dice que {app} está al día, o muestra la versión nueva con lo que cambió y ofrece instalarla. Acerca de también dice cuándo buscó {app} por última vez.

## Desactivar las búsquedas

Desactiva **Buscar actualizaciones automáticamente** en Acerca de. {app} ya no pregunta nada hasta que hagas clic en **Buscar ahora**. Nada más en {app} usa la red, y las previsualizaciones y miniaturas nunca lo hacen; consulta [Privacidad y seguridad](/docs/privacy-security/).

## Homebrew

Si instalaste {app} con Homebrew, igualmente se actualiza solo como se describe aquí. Por eso `brew upgrade` lo deja en paz; para actualizarlo también con Homebrew, añade `--greedy`:

```sh
brew upgrade --cask --greedy {tap}
```

Las dos formas instalan la misma app firmada.
