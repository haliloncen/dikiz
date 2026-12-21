---
title: Preguntas y respuestas
description: Precio, Macs, las previsualizaciones de Apple, otras apps de Quick Look y el nombre.
section: help
order: 2
---

## ¿Cuesta algo {app}?

No. {app} es gratis y de código abierto con la licencia [Apache 2.0](https://github.com/haliloncen/dikiz/blob/main/LICENSE). Consulta [Acerca de](/about/).

## ¿En qué Mac funciona?

En cualquier Mac con chip de Apple y macOS {macos} o posterior. Desde macOS 15 los antiguos plug-ins de Quick Look (`.qlgenerator`) ya no se cargan; {app} se basa en las extensiones de Quick Look más recientes que los sustituyeron.

## ¿Dónde lo consigo?

Descarga la imagen de disco desde la [página de inicio](/#install) o instálalo con Homebrew. [Instalar {app}](/docs/install/) te guía en las dos formas. Después, {app} se mantiene al día solo; consulta [Actualizaciones](/docs/updates/).

## ¿Sustituye a las previsualizaciones de Apple?

Solo donde lo hace mejor. Los archivos que macOS ya muestra bien, como fotos, PDF, documentos de Office y vídeos, no se tocan. Para Markdown, JSON, texto sin formato y algunos tipos más, macOS tiene su propia previsualización; {app} también los pide, y macOS decide cuál usa el Finder. Consulta [Tipos de archivo compatibles](/docs/file-types/).

## ¿Funciona con otras apps de Quick Look?

Sí, pero cuando dos apps quieren el mismo tipo, macOS elige una. Desactiva en Ajustes del Sistema las extensiones que no quieras; consulta [Solución de problemas](/docs/troubleshooting/).

## ¿Lee mis archivos o envía algo?

Solo lee un archivo para dibujar su previsualización, dentro del sandbox de Apple, y las previsualizaciones nunca cargan nada de la red. La app en sí solo busca actualizaciones, y puedes desactivarlo. No recopila nada. Consulta [Privacidad y seguridad](/docs/privacy-security/).

## ¿Puede editar archivos?

No. Quick Look solo muestra archivos; {app} nunca los cambia.

## ¿Por qué una miniatura es clara si mi Mac está en oscuro?

El Finder no les dice a las extensiones qué aspecto usa, y conserva las miniaturas que ha dibujado, así que las miniaturas son una tarjeta clara y neutra. Las previsualizaciones sí siguen el aspecto de tu Mac. Consulta [Miniaturas del Finder](/docs/thumbnails/).

## ¿Puedo pedir un tipo de archivo?

Sí: abre una issue en [GitHub](https://github.com/haliloncen/dikiz/issues). La página [Tipos de archivo compatibles](/docs/file-types/) muestra lo que {app} previsualiza ahora y lo que está previsto para más adelante.

## ¿Qué significa el nombre?

*{app}* significa en turco una mirada rápida por una rendija, que es justo para lo que sirve Quick Look.
