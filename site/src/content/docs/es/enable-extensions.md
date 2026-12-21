---
title: Activar las extensiones
description: Permite que macOS use las previsualizaciones y miniaturas de {app}, en Ajustes del Sistema.
section: start
order: 2
---

macOS solo ejecuta las extensiones de Quick Look de una app después de que las actives. {app} tiene una extensión de previsualización por cada familia de archivos y algunas para miniaturas, así que puedes quedarte exactamente con las que quieras.

## Activarlas

1. Abre **Ajustes del Sistema**.
2. Elige **General** y luego **Ítems de inicio y extensiones**.
3. Desplázate hasta **Extensiones**. Si la lista está ordenada por app, elige **Por categoría**.
4. Haz clic en el botón de información <kbd>ⓘ</kbd> junto a **Quick Look**.
5. Activa los elementos de {app} que quieras y haz clic en **OK**.

La app {app} tiene un botón **Abrir Ítems de inicio y extensiones** que te lleva directamente al paso 3.

Ahora selecciona un archivo en el Finder, por ejemplo una nota en Markdown o un proyecto 3MF, y pulsa <kbd>Espacio</kbd>.

## Qué elementos hay

| Elemento | Qué previsualiza |
|---|---|
| Markdown | Markdown, MDX, R Markdown, Quarto, notebooks de Jupyter, Mermaid |
| Code | Código fuente, configuración, registros, diffs, dotfiles, archivos `.env`, JSON |
| Plain | Archivos sin extensión y archivos que nadie más reclama |
| 3D Print | 3MF, G-code, STL, OBJ, PLY, glTF |
| Data | CSV y TSV, listas de propiedades, archivos de localización, SQLite, HAR |
| Archive and Package | Archivos comprimidos, instaladores, imágenes de disco, apps, binarios |
| Media, Design, Ebook, Diagram | Las familias con esos nombres |
| Folder | El contenido de las carpetas |
| Thumbnails | Iconos del Finder para texto, código, Markdown, impresiones 3D y más |

La lista exacta crece con cada [versión](/docs/file-types/).

## Desactivar una familia

Desactiva su elemento en la misma lista. El Finder vuelve a la previsualización que macOS tiene para esos archivos, o al icono sencillo. También puedes desactivar familias dentro de la app, en [Ajustes](/docs/settings/).

## Cuando {app} no está en la lista

- Comprueba que {app} está en tu carpeta **Aplicaciones** y ábrela una vez.
- Abre Terminal, ejecuta `qlmanage -r` y vuelve a mirar.
- ¿Sigue sin aparecer? Consulta [Solución de problemas](/docs/troubleshooting/).
