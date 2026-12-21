---
title: Privacidad y seguridad
description: Qué lee {app}, qué no hace nunca y cómo mantiene los secretos fuera de la vista.
section: app
order: 2
---

Quick Look abre archivos que todavía no has abierto, a veces archivos que acabas de descargar. {app} está hecho para que mirar un archivo sea siempre seguro.

## La red: solo la búsqueda de actualizaciones

Las extensiones de {app} se ejecutan en el sandbox de Apple y nunca cargan nada de internet: Mermaid, las fórmulas y los diagramas los dibuja código que está dentro de la app. Tres extensiones (Markdown, Diagram y Media) llevan el permiso de red saliente de Apple solo porque WebKit, que dibuja sus páginas, no puede iniciar sus procesos auxiliares sin él. Cada petición de esas páginas queda bloqueada por una lista de reglas de contenido y una Content-Security-Policy, así que no se descarga nada.

La app en sí hace un solo tipo de petición: una vez al día mientras está abierta, pregunta a `dikiz.halil.works` si hay una versión nueva y descarga la actualización de las versiones del proyecto en GitHub. Como cualquier búsqueda de actualizaciones, la petición le dice al servidor la versión de {app} y la de macOS, y nada sobre tus archivos. Puedes desactivar la búsqueda; consulta [Actualizaciones](/docs/updates/). {app} no tiene analíticas y no envía nada más a ningún sitio.

## No se ejecuta nada de un archivo

- Los scripts de los archivos Markdown, HTML y SVG no se ejecutan; solo se ejecuta el código de dibujo de {app}.
- Los archivos XML no cargan definiciones ni entidades externas.
- Los archivos comprimidos se leen, nunca se descomprimen en el disco, y ninguna otra app abre nada de lo que contienen.
- Los binarios se leen como datos: se listan sus arquitecturas y bibliotecas, pero no se carga ningún código.

## Los archivos secretos nunca se muestran

Antes de mostrar cualquier texto, {app} comprueba si el archivo contiene un secreto, por su contenido y por su nombre:

- claves privadas (claves PEM, OpenSSH y PuTTY) y archivos con nombres como `id_rsa` o `id_ed25519`;
- archivos `kubeconfig` con claves de cliente o tokens;
- credenciales de AWS y archivos `.netrc`, `.pgpass` y `.htpasswd`;
- archivos `.key`, `.p8`, `.p12` y `.pem` que contienen una clave privada.

Para estos archivos la previsualización solo muestra una tarjeta que dice que el contenido no se muestra, y no se dibuja ninguna miniatura. Esto no se puede desactivar.

La comprobación cubre todo lo que muestra una previsualización, no solo el principio del archivo: el final de un registro largo, un archivo dentro de un archivo comprimido, las partes decodificadas de un archivo web o de un notebook y el texto de un diagrama.

## Valores ocultos

- Los archivos `.env` y las plantillas como `.env.example` muestran sus claves, con los valores ocultos hasta que haces clic en **Mostrar valores**. Puedes cambiarlo en [Ajustes](/docs/settings/).
- Las cookies de los archivos HAR, las contraseñas de los perfiles de configuración y las claves de los archivos VPN también se ocultan.
- Los manifiestos de Secret de Kubernetes y los archivos con nombres como `secrets.yaml` muestran sus claves con todos los valores ocultos; los valores de contraseñas, tokens y claves de API de otros archivos YAML, JSON, TOML e INI se ocultan igual. **Mostrar valores** los revela.
- En todos los demás archivos de texto, de código y de configuración, incluidos los de inicio de la shell como `.zshrc`, las listas de propiedades, Markdown y los archivos dentro de archivos comprimidos, se ocultan siempre los formatos de token conocidos (como los tokens de GitHub, Slack y Stripe y las claves de acceso de AWS), las contraseñas en las URL y los valores de las variables con nombre de contraseña o token, sea cual sea el ajuste. En una previsualización de código, **Mostrar valores** los revela solo para ese vistazo.

## Cuando macOS muestra el archivo

Algunos tipos se quedan con las extensiones de Apple: macOS conserva las previsualizaciones de `.txt`, `.csv` y `.svg`, y a menudo las miniaturas de `.py`, `.md`, `.json` y `.log` (consulta [Miniaturas del Finder](/docs/thumbnails/)). Lo que muestra Apple queda fuera de la protección de {app}: una clave privada en un archivo así puede aparecer en su previsualización o en su icono, y la previsualización de SVG de Apple puede cargar imágenes y estilos de internet.

## Archivos comprimidos con trampa

Las previsualizaciones de archivos comprimidos avisan de las entradas con `../` o rutas absolutas, de los nombres con caracteres de derecha a izquierda y de los archivos que crecerían muy por encima de su tamaño al descomprimirse. Los archivos dentro de archivos se abren como máximo a dos niveles, y cada listado tiene un límite de tiempo, de entradas y de bytes.

## Registros

{app} solo escribe en el registro del sistema lo que ayuda a encontrar un fallo, como cuánto tardó una previsualización. Las rutas y el contenido de los archivos se marcan como privados, así que no aparecen en los registros que compartes.
