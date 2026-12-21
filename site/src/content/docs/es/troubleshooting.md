---
title: Solución de problemas
description: Qué hacer cuando una previsualización no aparece, se ve mal o viene de otra app.
section: help
order: 1
---

## Un archivo no muestra previsualización, o una muy sencilla

Recorre esta lista de arriba abajo; la mayoría de los problemas terminan en el primer o segundo paso.

1. **La extensión está desactivada.** Abre Ajustes del Sistema › General › Ítems de inicio y extensiones › Quick Look y comprueba que el elemento de {app} para esa familia está activado. Consulta [Activar las extensiones](/docs/enable-extensions/).
2. **La familia está desactivada en la app.** Abre {app} y comprueba su interruptor en [Ajustes](/docs/settings/).
3. **Quick Look aún no se ha enterado.** Haz clic en **Actualizar Vista Rápida** en la sección General de {app}, o recarga la lista de extensiones de Quick Look y sus miniaturas en Terminal:

   ```sh
   qlmanage -r
   qlmanage -r cache
   ```

   Después, relanza el Finder: mantén pulsada <kbd>⌥</kbd>, haz clic en el Finder en el Dock con la tecla Control pulsada y elige **Relanzar**.
4. **{app} no está donde macOS lo espera.** Asegúrate de que está en **Aplicaciones** y ábrela una vez.
5. **Responde otra previsualización.** La sección Diagnóstico de la app muestra qué extensión responde para el archivo; consulta más abajo.

## Aparece la previsualización de otra app

Cuando dos apps tienen una extensión para el mismo tipo, macOS elige una. En Ajustes del Sistema › General › Ítems de inicio y extensiones › Quick Look, desactiva las extensiones de la otra app para los tipos que quieras que muestre {app} y luego ejecuta `qlmanage -r`.

## Markdown, JSON o el texto sin formato siguen pareciendo la previsualización de Apple

macOS tiene sus propias previsualizaciones para Markdown, JSON, XML, listas de propiedades y texto sin formato. {app} pide estos tipos, pero macOS decide qué previsualización gana, y eso puede cambiar de una versión de macOS a otra. La sección Diagnóstico de {app} te dice cuál responde. Los modelos STL, OBJ y PLY van a {app} mientras **Previsualizar archivos STL, OBJ y PLY con {app}** esté activado en General.

## Los archivos `.ts` muestran un icono de vídeo

macOS da a los archivos `.ts` el tipo de vídeo MPEG, porque la misma extensión se usa para flujos de vídeo. {app} mira dentro y previsualiza TypeScript como código cuando pulsas <kbd>Espacio</kbd>, pero la miniatura del Finder sigue siendo el icono de vídeo. Los archivos `.mts` y `.cts` funcionan igual.

## Una miniatura está desactualizada

El Finder conserva las miniaturas que ha dibujado. Ejecuta `qlmanage -r cache` y relanza el Finder; consulta [Miniaturas del Finder](/docs/thumbnails/).

## Un archivo grande solo muestra su principio

Es el límite para archivos grandes, y la nota de arriba dice cuánto se muestra. Para verlo entero, abre el archivo en una app.

## Un archivo dice que su contenido no se muestra

{app} ha reconocido una clave privada o un archivo de credenciales y lo mantiene fuera de la vista a propósito. Consulta [Privacidad y seguridad](/docs/privacy-security/).

## Comprobarlo desde Terminal

Para ver una previsualización sin el Finder, ejecuta:

```sh
qlmanage -p ~/Desktop/notes.md
```

Cierra la ventana con <kbd>Esc</kbd>. Para listar las extensiones de previsualización de {app} tal como las ve macOS:

```sh
pluginkit -m -p com.apple.quicklook.preview | grep {bundle}
```

Un `+` delante de un nombre significa que la activaste, y un `-`, que la desactivaste.
