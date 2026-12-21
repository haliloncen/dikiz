---
title: "Desinstalar {app}"
description: Elimina la app, sus ajustes y sus miniaturas, y devuelve al Finder sus propias previsualizaciones.
section: help
order: 3
---

## Eliminar la app

1. Abre {app} y desactiva **Previsualizar archivos STL, OBJ y PLY con {app}** en General. Vuelven las previsualizaciones 3D de Apple; si no, macOS las dejaría desactivadas incluso después de borrar la app.
2. Sal de {app} si está abierta.
3. Mueve {app} de **Aplicaciones** a la Papelera.
4. Recarga Quick Look y sus miniaturas en Terminal:

   ```sh
   qlmanage -r
   qlmanage -r cache
   ```

5. Relanza el Finder: mantén pulsada <kbd>⌥</kbd>, haz clic en el Finder en el Dock con la tecla Control pulsada y elige **Relanzar**.

El Finder vuelve a las previsualizaciones y los iconos que macOS tiene para esos archivos. Si instalaste con Homebrew, ejecuta `brew uninstall --cask {tap}` en lugar de los pasos 2 y 3.

> [!WARNING]
> Si ya borraste {app} y los archivos STL, OBJ o PLY no tienen previsualización 3D, vuelve a activar la de Apple en Terminal con `pluginkit -e default -i com.apple.HydraQLPreviewExtension`.

## Eliminar sus ajustes

Los ajustes están en el contenedor del grupo de apps. Para eliminarlos también, mueve esta carpeta a la Papelera cuando la app ya no esté:

```text
~/Library/Group Containers/{group}
```

En el Finder, elige **Ir › Ir a la carpeta** (<kbd>⇧</kbd><kbd>⌘</kbd><kbd>G</kbd>), pega la ruta y mueve la carpeta a la Papelera. Con Homebrew, `brew uninstall --zap --cask {tap}` elimina la app junto con sus ajustes y cachés.

> [!TIP]
> Para dejar de usar {app} durante un tiempo sin eliminarla, desactiva sus elementos en Ajustes del Sistema › General › Ítems de inicio y extensiones › Quick Look.
