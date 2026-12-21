---
title: Miniaturas del Finder
description: Iconos del Finder legibles para texto, código, Markdown, impresiones 3D y más.
section: files
order: 2
---

El Finder dibuja un icono para cada archivo. Con {app}, los iconos de los archivos que conoce muestran lo que hay dentro, para que puedas distinguirlos sin abrirlos.

![Iconos del Finder de archivos Markdown, de código y G-code dibujados por {app}](/shots/finder-thumbnails.webp "Miniaturas en una ventana del Finder")

## Qué tiene miniatura

- **Texto, código, configuración y Markdown:** las primeras líneas en color sobre una tarjeta clara, con la extensión como insignia. Markdown muestra su título y sus primeros párrafos; el frontmatter tiene su propia línea.
- **Archivos sin extensión:** Dockerfile, LICENSE, dotfiles y scripts tienen la misma tarjeta cuando contienen texto. Los archivos binarios conservan su icono habitual.
- **Impresión 3D:** un proyecto 3MF muestra la imagen de su placa, el G-code su trayectoria y el STL su modelo.
- **Archivos comprimidos, paquetes y multimedia:** imágenes guardadas dentro del archivo, como el icono de una app o la carátula de un álbum.
- **Secretos:** las claves privadas y los archivos de credenciales nunca se dibujan; conservan su icono sencillo. Los Secrets de Kubernetes, los archivos `secrets.yaml` y los valores de contraseñas o tokens de los archivos YAML, JSON y TOML se dibujan solo con sus claves.

## Cuando macOS dibuja el icono

macOS sigue dibujando algunos tipos por su cuenta, a menudo `.py`, `.md`, `.json`, `.log`, `.txt` y `.csv`, sobre todo archivos que ya había dibujado antes de instalar {app}; cerrar sesión y volver a entrar puede cambiarlo. Esos iconos son de Apple: muestran el archivo tal cual, incluida una clave privada, y sin la corrección de {app} para el texto en turco. La protección de secretos de {app} solo cubre los iconos y las previsualizaciones que dibuja {app}. La sección **Diagnóstico** de la app muestra a qué extensión va cada tipo.

## Por qué las miniaturas siempre son claras

El Finder no le dice a una extensión si tu Mac está en modo claro u oscuro, y conserva las miniaturas que ha dibujado. Por eso las miniaturas son una tarjeta clara y neutra, como las de Apple, y no cambian con los ajustes de {app}.

## Volver a dibujar las miniaturas

El Finder conserva las miniaturas hasta que un archivo cambia. Para que se vuelvan a dibujar todas, por ejemplo después de actualizar {app}, ejecuta esto en Terminal:

```sh
qlmanage -r cache
```

Después, relanza el Finder: mantén pulsada <kbd>⌥</kbd>, haz clic en el Finder en el Dock con la tecla Control pulsada y elige **Relanzar**.

## Desactivar las miniaturas

Desactiva los elementos de miniaturas de {app} en Ajustes del Sistema, como se explica en [Activar las extensiones](/docs/enable-extensions/). El Finder vuelve a sus propios iconos.
