---
title: Ajustes
description: La ventana de ajustes de {app}, sección por sección, y dónde se guardan tus elecciones.
section: app
order: 1
---

Abre {app} desde la carpeta Aplicaciones para cambiar sus ajustes. La ventana tiene cinco secciones en la barra lateral, y <kbd>⌘</kbd><kbd>1</kbd> a <kbd>⌘</kbd><kbd>5</kbd> saltan entre ellas. Un cambio se aplica al momento: las extensiones leen los ajustes cada vez que dibujan, así que la siguiente previsualización que abras lo sigue. La app no tiene que quedarse abierta.

## General

![La sección General de la ventana de ajustes de {app}](/shots/settings-general.webp "General")

- **Tema:** **Automático** sigue el aspecto de tu Mac; **Claro** y **Oscuro** mantienen las previsualizaciones en un solo aspecto. Las miniaturas son siempre claras.
- **Tamaño del código:** el tamaño del texto en las previsualizaciones de código, de 9 a 24 puntos.
- **Mostrar números de línea** en las previsualizaciones de código.
- **Ocultar valores en archivos .env:** activado al principio; consulta [Privacidad y seguridad](/docs/privacy-security/).
- **Miniaturas para archivos de texto simple y desconocidos:** iconos del Finder para dotfiles y otros archivos de texto sin un tipo conocido.
- **Abrir Ítems de inicio y extensiones…** abre la lista de Quick Look de Ajustes del Sistema, donde [activas las extensiones](/docs/enable-extensions/).
- **Mostrar la barra de {app} bajo las previsualizaciones:** activado al principio. Una línea fina bajo cada previsualización con el icono y el nombre de {app}, y el tipo y el tamaño del archivo, para que sepas que la ha dibujado {app}. No aparece en previsualizaciones pequeñas, como la vista en columnas del Finder, ni nunca en las miniaturas.
- **Actualizar Vista Rápida** reinicia el agente de miniaturas del Finder y vacía su caché, para que los tipos de archivo que macOS dibujaba antes de instalar {app} pasen a {app}. {app} lo hace por sí solo una vez después de cada instalación y actualización.
- **Previsualizar archivos STL, OBJ y PLY con {app}:** activado al principio. Desactiva la previsualización 3D de Apple para tu cuenta de usuario, para que {app} muestre estos modelos. Desactívalo para devolvérselos a Apple, y antes de borrar {app}: consulta [Desinstalar {app}](/docs/uninstall/).
- **Restaurar valores por omisión** deja cada ajuste como estaba al principio.

## Familias

![La sección Familias, con un interruptor para cada familia de archivos](/shots/settings-families.webp "Familias")

Cada familia de archivos tiene un interruptor, con los tipos de archivo que cubre y si dibuja previsualizaciones, miniaturas o ambas. Una familia desactivada rechaza sus archivos, y el Finder muestra la previsualización que macOS tiene para ellos, o su icono simple. **Activar todo** y **Desactivar todo** cambian todas las familias a la vez.

Para dejar un tipo a otra app, desactiva la extensión de {app} en Ajustes del Sistema; consulta [Activar las extensiones](/docs/enable-extensions/).

## Probar un archivo

![Probar un archivo con un archivo GDScript, sus miniaturas y sus tiempos](/shots/settings-try-file.webp "Probar un archivo")

Suelta un archivo en cualquier parte de la ventana o haz clic en **Elegir archivo…**. {app} lo dibuja con el mismo código que usan sus extensiones y muestra:

- la previsualización, con el aspecto que eliges encima: el de los ajustes, claro u oscuro;
- la miniatura en los tamaños del Finder, con su etiqueta;
- una nota cuando el Finder haría otra cosa, como mostrar la previsualización de Apple;
- en **Detalles**, el tipo del archivo, las extensiones que responderían y cuánto tardó el dibujo.

No se registra ni se guarda nada en caché, así que probar un archivo no cambia nada en el Finder.

## Diagnóstico

![Diagnóstico, que muestra qué extensión responde para cada tipo](/shots/settings-diagnostics.webp "Diagnóstico")

A macOS no se le puede preguntar qué extensión usa Quick Look para un archivo, así que Diagnóstico lo predice a partir de las extensiones instaladas y las reglas de Apple. Escribe extensiones, nombres de archivo o tipos como `net.daringfireball.markdown` en el campo de búsqueda, o haz clic en **Todos los tipos del catálogo**. Para cada uno ves:

- el tipo que macOS le da;
- qué previsualización y qué miniatura responden, las de {app} o las de otra app, y por qué;
- otras apps cuyas extensiones quieren el mismo tipo.

**Copiar informe** copia el resultado como texto, para un informe de error. **Extensiones de Vista Rápida instaladas** enumera todas las extensiones de tu Mac, quién las hizo, si están activadas y cuántos tipos reclaman.

## Acerca de

![La sección Acerca de, con la versión, el grupo Actualizaciones y el software de otros autores](/shots/settings-about.webp "Acerca de")

La versión de {app}, el grupo **Actualizaciones** y el software de otros autores que usa, cada uno con su licencia.

- **Buscar actualizaciones automáticamente** y **Buscar ahora:** consulta [Actualizaciones](/docs/updates/).

## Lo que no puedes desactivar

Las contraseñas, los tokens y las claves de los archivos de texto, de código y de configuración, como los de inicio de la shell (`.zshrc`), los perfiles de configuración y las URL, se enmascaran siempre, esté como esté el interruptor. En una previsualización de código, **Mostrar valores** los revela solo para ese vistazo.

Las claves privadas y los archivos de credenciales nunca se muestran ni se dibujan. Ningún ajuste lo cambia; consulta [Privacidad y seguridad](/docs/privacy-security/).

## Dónde se guardan los ajustes

En el contenedor del grupo de apps `~/Library/Group Containers/{group}/`. Las extensiones los leen cada vez que dibujan, así que un cambio se aplica a la siguiente previsualización que abras.
