# Nuvia Editor

```powershell
build\nuvia.exe edit examples\hello
```

| Panel | Qué hace |
|---|---|
| Toolbar | Save, New (escena), Undo/Redo, Play/Stop, `+ Node`, Del, Up/Down (orden), In/Out (reparentar), herramientas Move/Rot/Scale |
| Tabs | Pestañas **Scene** / **Script** (editor de código integrado) |
| Scene | Árbol de nodos; clic = seleccionar; **arrastrar una fila** sobre otra = reparentar/reordenar (antes / después / dentro); Duplicate; Set Main |
| Viewport | Clic = seleccionar, arrastrar = herramienta activa, rueda = zoom, botón central/derecho = desplazar, `F` = encuadrar |
| Inspector | Nombre, visibilidad, transformación y propiedades según el tipo, script (Set/Create/Edit/Ext/Clear) |
| Files | `.nscn` abre la escena, `.ks` abre el editor de código, imagen asigna textura al Sprite2D o Mesh3D elegido, `.glb`/`.gltf`/`.obj` asigna modelo al Mesh3D elegido, `.ttf` asigna fuente al Label elegido |
| Console | Salida (`print`, errores) del juego lanzado con Play |

## Herramientas del viewport

| Tecla | Herramienta | Modificadores |
|---|---|---|
| `W` | Move (con gizmo de ejes) | Ctrl = snap 8 px |
| `E` | Rotate (círculo) | Shift = snap 15° |
| `R` | Scale (esquinas) | — |
| `B` | Paint (TileMap seleccionado, ver TILEMAP.md) | Shift = borrar |

Flechas = empujar el nodo seleccionado.

## Escenas 3D

Con nodos 3D la pestaña Scene muestra la vista 3D (clic derecho = orbitar, central = desplazar, rueda = zoom, clic = seleccionar). Ver [3D.md](3D.md).

## Aspecto y menús

Tema oscuro con tipografía IBM Plex (licencia OFL, incrustada). La barra superior agrupa las funciones en menús:

| Menú | Contenido |
|---|---|
| File | Nueva escena, Guardar, Exportar (Windows/Linux/macOS/Android; ejecuta `nuvia export`), Salir |
| Edit | Deshacer/Rehacer, Duplicar, Borrar, subir/bajar/indentar/sacar del padre |
| Node | Añadir nodo por categorías: Core, Visual, Physics, Touch controls |
| Run | Play, Pause, Stop |
| Project | Escena principal, refrescar archivos |

En el centro están los botones de transporte con icono: **Play** (verde), **Pause** y **Stop** (rojo). Pause congela el juego (el editor escribe `pause`/`run` en `<proyecto>/.nuvia/control`, que el juego lanzado con `--control` consulta). Los botones de herramienta (Move/Rotate/Scale/Paint/Fit) están en la barra de pestañas, y todos los botones de icono muestran un tooltip.

La consola tiene dos pestañas: **Output** y **Problems** (lista de errores/avisos del script abierto; clic = saltar a la línea).

## Editor de código (pestaña Script)

Resaltado de sintaxis KScript, números de línea, auto-indentado, Tab/Shift+Tab, selección, portapapeles, deshacer/rehacer propio. `Ctrl+S` guarda el script.

**Diagnóstico en vivo.** 2 segundos después de dejar de escribir se analiza el script y se subrayan los problemas (rojo = error, amarillo = aviso, azul = nota) con un icono en el margen. Cada diagnóstico explica el problema y da una recomendación aproximada: nombres o funciones desconocidos ("¿quisiste decir…?"), número de argumentos incorrecto en funciones propias, reasignar una `const`, variables sin declarar, código inalcanzable, `while true` sin `break`, división entera de literales, `=` en lugar de `==`, etc. El resumen está en la barra inferior y el detalle en la pestaña Problems.

**Documentación al pasar el ratón.** Si dejas el puntero sobre una función, propiedad o keyword ~0,5 s aparece una tarjeta flotante con la firma, una descripción corta y un ejemplo. Sobre un subrayado muestra el diagnóstico. Funciona con las funciones del motor y con las tuyas: escribe comentarios `##` justo encima de la declaración.

```
## Mueve el nodo en una dirección
## Uso: {mover(Vec2(1, 0), 2.0)}
func mover(dir, cantidad = 1.0):
    position += dir * cantidad
```

Las líneas que empiezan por `Uso:`, `Usage:`, `Ejemplo:` o `Example:` forman el ejemplo (las llaves `{}` son opcionales); el resto es la descripción. Vale también para `var`, `const` y `signal`.

## Pantalla de bienvenida y proyectos

`nuvia edit` **sin carpeta** abre la pantalla de bienvenida: lista de proyectos conocidos (`~/.nuvia/projects.txt`), con buscador, **Open**, **Pin/Unpin** (los fijados salen arriba), **Remove** (solo quita de la lista) y **Delete** (borra la carpeta del disco; pide pulsar dos veces). Abajo/arriba: abrir por ruta y crear proyecto nuevo. `nuvia edit <carpeta>` sigue abriendo ese proyecto directo, y *File > Projects...* vuelve a la bienvenida. El editor nunca abre un proyecto por su cuenta.

## Espacios de trabajo

Tres zonas: **2D**, **3D** y **Script** (pestañas grandes arriba; al abrir una escena se elige 2D o 3D según su contenido). Cada una tiene su propia barra de herramientas. En 2D: **Mano** (Q, solo navega, no toca la escena), Mover (W), Rotar (E), Escalar (R), Pintar (B), Encuadrar (F).

- **Gizmos**: ejes rojo/verde de 3 px con zona de agarre de 10 px, cuadrado central para mover libre, anillo de rotación y esquinas de escala; se iluminan al pasar el ratón y el cursor cambia.
- **Campos numéricos**: arrastra para cambiar el valor, **doble clic para escribir**.
- **Cursores**: I-beam sobre campos de texto y el editor de código, flechas ↔ sobre números, mano con la herramienta Mano, cruz al mover.
- **Archivos** en árbol (carpetas plegables); cada nodo con script muestra un botón de script para abrirlo.

## Editor de código

- **Pestañas de documentos**: varios scripts abiertos a la vez (barra sobre el código, punto naranja = sin guardar, `x` o `Ctrl+W` cierran, `Ctrl+Tab` cambia). Guardar (`Ctrl+S`) guarda todos; cerrar un script sucio lo guarda.
- **Buscar / reemplazar**: `Ctrl+F` (con el texto seleccionado lo usa de búsqueda), `Ctrl+H` añade el campo de reemplazo; `Enter` / `F3` siguiente, `Shift+Enter` / `Shift+F3` anterior, `Tab` cambia de campo, `Esc` cierra. Marca todas las coincidencias y cuenta "3 of 12". No distingue mayúsculas.
- **Autocompletado**: aparece al escribir 2 letras, tras un `.` o con `Ctrl+Space`. Ofrece keywords, tipos, funciones del motor, miembros del receptor (`Input.` → `get_axis`, ...) y los nombres de tu propio script, con la firma al lado. `Up/Down` eligen, `Tab`/`Enter`/clic aceptan, `Esc` cierra.
- **Líneas**: `Ctrl+/` comenta/descomenta, `Ctrl+D` duplica, `Alt+Up/Down` mueve las líneas seleccionadas. Se resaltan los paréntesis/corchetes/llaves que se corresponden.
- **Varios cursores**: `Alt+clic` añade un cursor (otra vez en el mismo sitio lo quita), `Ctrl+Alt+Up/Down` añade uno encima/debajo. Escribir, `Backspace`, `Supr`, `Enter`, `Tab`, pegar y las flechas actúan en todos a la vez; un clic normal, una selección o `Esc` los quitan. Todo es un único paso de deshacer.
- **Cierre automático**: al escribir `(` `[` `{` `"` `'` se pone el cierre; escribir el cierre lo "salta"; `Backspace` entre un par vacío borra los dos; `Enter` entre `[` y `]` abre una línea con sangría; con texto seleccionado, el símbolo lo envuelve. Las comillas no se cierran pegadas a una palabra (apóstrofos).
- **Más atajos**: `Ctrl+Shift+K` borra la línea, `Ctrl+Enter` / `Ctrl+Shift+Enter` abre una línea debajo / encima, `Ctrl+L` selecciona la línea, `Ctrl+]` / `Ctrl+[` sangra / quita sangría, `Shift+Alt+Up/Down` duplica las líneas. Se dibujan guías de sangría.
- **Ratón**: doble clic selecciona la palabra, triple clic la línea, `Shift+rueda` desplaza en horizontal. Barra de desplazamiento arrastrable con marcas de errores/avisos en el carril.
- La fuente es JetBrains Mono (OFL, `src/editor/fonts/`) a 18 px con celda de 11 px.

## Gizmos 3D

Con un nodo 3D seleccionado: **Mover** (W, ejes del mundo), **Rotar** (E, anillos alrededor de los ejes del mundo; `Shift` = saltos de 15 deg) y **Escalar** (R, ejes locales). Tamaño constante en pantalla, el eje bajo el ratón se ilumina, `Ctrl` ajusta a una rejilla (0.5 / 0.1). **Mano** (Q): arrastrar con el izquierdo orbita, `Shift` desplaza; no edita nada. Cada gesto queda en el visor de eventos.

## Tamaño de la interfaz y paneles

*View* (o `Ctrl +` / `Ctrl -` / `Ctrl 0`): 100 %, 110 %, 125 %, 150 %, 175 %, 200 %. Las fuentes se vuelven a dibujar al tamaño exacto (nítidas, no estiradas) y se recuerda en `~/.nuvia/editor.txt`. El tamaño efectivo se limita para que los paneles sigan cabiendo en la ventana (con una ventana pequeña el 200 % baja solo). Los anchos de los paneles se adaptan a la ventana; tamaño mínimo 900 x 560.

El árbol de escena tiene **filtro** (escribe parte del nombre), **plegado** de ramas (flecha; se despliega solo al seleccionar un nodo desde el viewport) y un **ojo** por nodo para ocultarlo (se guarda en la escena).

## Ajustes del proyecto

*Project > Project settings...*: nombre, escena principal, tamaño, orientación, FPS máximo, renderer 3D, resolución y suavizado 3D, icono, paquete Android, versión. **Apply** escribe `project.nuvia` (todas las claves se conservan).

## Visor de eventos

Pestaña **Events** de la consola: nodo añadido/borrado/duplicado/reordenado/movido, arrastres de mover/rotar/escalar, ediciones del inspector, deshacer/rehacer, guardados, play/stop.

## Árbol de escena: selección, copiar y bloquear

- `Ctrl+clic` suma o quita un nodo de la selección, `Shift+clic` selecciona un rango. Borrar (`Supr`) y duplicar (`Ctrl+D`) actúan sobre todos los seleccionados (si uno es hijo de otro seleccionado, solo cuenta el padre). El inspector edita el último nodo marcado.
- `Ctrl+C` / `Ctrl+X` / `Ctrl+V` copian, cortan y pegan nodos con sus hijos a través del portapapeles del sistema (se pueden pegar en otra escena u otro proyecto). Se pega dentro del nodo seleccionado.
- Doble clic en un nodo lo renombra (también `F2`).
- El candado de cada fila (aparece al pasar el ratón) bloquea el nodo: no se puede elegir con el clic ni arrastrar en la vista 2D/3D, pero sigue seleccionable desde el árbol. Se guarda en la escena como `locked = true`.

## Viewport 2D y consola

- **Imán**: el chip de abajo a la izquierda del viewport cambia el paso (apagado, 4, 8, 16, 32, 64 px). Con el imán encendido, mover va a la cuadrícula (se dibuja una cuadrícula fina con ese paso), rotar de 15° en 15°, escalar de 0,1 en 0,1 y las flechas mueven un paso. `Ctrl` invierte el imán mientras arrastras (con el imán apagado, `Ctrl` ajusta a 8 px). Junto al chip se ve la posición del ratón en unidades del mundo y el zoom.
- `Espacio` + arrastrar mueve la vista (además del botón central/derecho y la herramienta Mano). `F` encuadra el nodo seleccionado (o la ventana del juego si no hay uno).
- **Salida**: filtro de texto, filtro de nivel (todo / avisos+ / solo errores; el nivel se deduce de las palabras `error`, `warn`, `panic`, `failed`), copiar todo, y las líneas con `archivo.ks:N` son un enlace que abre el script en esa línea.

## Buscador global

`Ctrl+P` (o Editar > Buscar en todo) abre un buscador único, difuso (las letras pueden estar separadas: `plks` encuentra `player.ks`). Sin escribir muestra los scripts abiertos y los archivos recientes. Con texto busca archivos y nodos de la escena (y comandos cuyo nombre contenga lo escrito). Prefijos: `>` solo comandos (`Ctrl+Shift+P`, la paleta: guardar, deshacer, jugar, exportar, zoom de la interfaz...), `@` solo nodos, `:N` salta a la línea N del script abierto. `↑/↓` o `Tab` mueven, `Enter` o clic abren, `Esc` cierra. Funciona desde cualquier pestaña, también con el foco en el código.

## Menús contextuales y selector de nodos

- **Clic derecho en un nodo** del árbol: añadir hijo, renombrar (`F2`), duplicar, borrar, mover, sacar del padre, adjuntar un script nuevo o abrir/quitar el que tiene. En el hueco vacío del árbol, lo mismo para el nodo seleccionado.
- **Clic derecho en Archivos**: sobre un archivo (abrir, mostrar en el sistema, renombrar, borrar, crear aquí), sobre una carpeta (nueva carpeta/script/escena, renombrar, borrar con confirmación) o en el hueco vacío. Las carpetas vacías se ven en el árbol. Renombrar no actualiza las rutas que otros archivos escriben del antiguo nombre.
- **Añadir nodo** (`+`, `Ctrl+A` o menú Nodo): ventana con buscador (nombre, etiquetas y descripción), secciones **Favoritos** (estrella), **Recientes** y categorías, y a la derecha la descripción del nodo. `↑/↓` mueven, `Enter` o doble clic crean, `Esc` cierra. Favoritos y recientes se guardan en `~/.nuvia/editor.txt`.
- Los iconos del editor son SVG (`tools/icons/`, ver `docs/ICONS.md`).

## Rendimiento

El editor dibuja por eventos: sin entrada del usuario duerme (`SDL_WaitEventTimeout`) y despierta para el parpadeo del cursor, los tooltips, la salida del juego en ejecución y los mensajes de estado. En reposo gasta ~0 % de CPU (antes ~26 % de un núcleo). `NUVIA_EDITOR_NOIDLE=1` lo desactiva.

## Revisión de comodidad (v0.2.x)
- **Script**: `Ctrl + rueda` cambia el tamaño del texto (se guarda). Clic derecho: cortar/copiar/pegar, buscar, reemplazar, ir a la línea, comentar, duplicar, sangría. Deshacer/rehacer restauran también el cursor y los cursores múltiples. Al completar una función se añaden los paréntesis (el cursor entra si lleva argumentos) y las cadenas de `Input.is_action_pressed("…")`, `change_scene("…")`, `get_node("…")`, `Audio…` y `connect("…")` se autocompletan (acciones, escenas, sonidos, rutas de nodo, señales del script). A la izquierda hay la lista de scripts del proyecto y el esquema (funciones, señales, variables) del abierto.
- **Pestañas**: secciones 2D / 3D / Script / Idiomas con el ancho de su nombre; las escenas abiertas son pestañas a la derecha, con `+` para crear una al vuelo. Las herramientas (mano, mover, rotar, escalar, pintar, encuadrar) flotan en la esquina del viewport. Idiomas lista sus archivos `.nlf` a la izquierda (doble clic en un `.nlf` de Archivos abre la pestaña en él; `+` crea otro).
- **Jugar**: ▶ juega desde la escena principal (F5), el segundo botón solo la escena abierta (F6) y la flecha lista todas las escenas del proyecto.
- **Fuente del código**: *Ver ▸ Fuente del código* alterna JetBrains Mono Regular (por defecto) y Medium (más gruesa); `Ctrl+rueda` cambia el tamaño. Licencia OFL en `src/editor/fonts/JetBrainsMono-OFL.txt`.
- **Selector visual** (botón de carpeta junto a los campos de ruta del inspector y de los ajustes del proyecto): imágenes, fuentes, scripts, escenas, nodos (para juntas) y carpetas (bienvenida), con filtro y también escribiendo la ruta a mano.
- **Campos numéricos**: un clic escribe el valor y arrastrar lo cambia; en *Ver ▸ Edición* se puede volver a doble clic.
- **Selección por rectángulo** en 2D y 3D (arrastrar en vacío; Ctrl/Mayús suma; toca o contiene).
- **Paneles**: las barras finas entre paneles se arrastran (se guardan; *Ver ▸ Restablecer tamaño de paneles*). La estructura (`layout.odin`: `Panel_Id`, `Dock_Area`, `Layout.dock`) ya reparte los paneles por una tabla para poder recolocarlos en el futuro.
- **Barra de título** oscura en Windows; tooltips más grandes; la bienvenida es una lista de proyectos con cuatro acciones (Abrir, Fijar, Quitar de la lista, Borrar) que cambian según el proyecto elegido.
- **Idiomas**: el editor habla en, es, pt, fr y de (*Ver ▸ Idioma*). Los juegos usan archivos `.nlf` (ver I18N.md): la pestaña **Idiomas** los edita como tabla y `tr()`/`Label` traducen en tiempo de ejecución.

## Atajos

`Ctrl+S` guardar, `Ctrl+Z` / `Ctrl+Y` deshacer/rehacer, `Ctrl+D` duplicar, `Supr` borrar, `F5` jugar, `F` encuadrar, `Q/W/E/R` herramientas.

El editor no ejecuta scripts: **Play** lanza el juego en otro proceso (`nuvia run <proyecto> --scene <escena>`), con la salida en `<proyecto>/.nuvia/play.log`.

## Limitaciones actuales

UI en inglés; sin tests automáticos de UI (se probó con ratón simulado y capturas: variables `NUVIA_EDITOR_SHOT[_FRAMES]`, `NUVIA_EDITOR_SCRIPT`, `NUVIA_EDITOR_MOUSE`, `NUVIA_EDITOR_SWITCH=a.ks,b.ks` (clics simulados en Archivos), `NUVIA_EDITOR_KEYS="texto{ctrl+f}"` (teclas simuladas), `NUVIA_EDITOR_G3TEST`, `NUVIA_EDITOR_SETTINGS`, `NUVIA_EDITOR_NODEMENU` guardan una captura de la ventana del editor y salen); el editor de código no tiene plegado de bloques, ni multi-cursor. El diagnóstico es heurístico: puede avisar de cosas que en runtime funcionan (propiedades dinámicas) o no detectar errores de tipo.

## Revisión de comodidad II (v0.2.x)

- **Barras entre paneles**: ahora sí se arrastran (los eventos del ratón llegaban en píxeles y las barras trabajan en unidades de UI; con escala distinta de 1 no coincidían).
- **Campos**: al empezar a editar un texto o número se selecciona todo su valor (*Ver ▸ Edición* lo desactiva).
- **Diálogos** (renombrar, crear, borrar): el fondo se oscurece y llevan marco de acento.
- **Nombres repetidos**: varios nodos hermanos pueden llamarse igual; el editor solo numera los nodos recién creados. `get_node("X")` devuelve el primero.
- **Soltar un nodo en el script con Ctrl**: solo declara la variable (no deja el nombre suelto en una línea nueva si soltaste sobre una línea vacía).
- **Autocompletado**: tras una variable (p. ej. `player.`) ofrece lo que tienen los nodos, no las funciones de `Input`/`Game`; `get_axis`/`get_vector` completan acciones.
- **Proyecto limpio**: *Nuevo proyecto* tiene la casilla "Incluir un ejemplo pequeño" (apagada = escena vacía). CLI: `nuvia new <dir> [nombre] [--empty]`.
- **Gravedad 2D del proyecto**: *Proyecto ▸ Ajustes* (`gravity` en `project.nuvia`, 980 por defecto); los scripts pueden cambiarla con `Physics2D.gravity`.
- **Ratón en scripts**: `Input.mouse_delta` y `Input.mouse_mode = "visible" | "hidden" | "confined" | "captured"`.
- Plan de mejoras del editor (localización, alfabetos, consola, edición en vivo, ajustes): `docs/EDITOR_PLAN.md`.

## Editor languages

English, Español, Português, Français, Deutsch, Русский, 日本語, 简体中文 and 한국어 (View > Language). The texts are a table
(`tools/gen_editor_lang.py` + one `tools/gen_editor_lang_<code>.txt` per extra language; run the script to regenerate
`src/editor/lang/editor.nlf`). The ru/ja/zh/ko translations are machine-made and have not been reviewed by native speakers.

Japanese, Chinese and Korean need the Noto Sans CJK files (10-18 MB each, SIL OFL), which are not embedded:

```
nuvia fonts install ja|ko|zh|tc|all    # downloads them into <nuvia dir>/fonts/
```

Without them those characters show as `?` (the editor prints a note to stderr). Self-test hook: `NUVIA_EDITOR_LANG=ja`.

## Project settings search

The box above the section list filters every setting by its label (in the editor language or in English) and shows the section it lives in; clicking a result opens that section. Self-test hook: `NUVIA_EDITOR_SETTINGS_QUERY=text`.

## Colour picker

Colour properties show a swatch and a hex field (`#RRGGBB` or `#RRGGBBAA`). Clicking the swatch opens a picker: saturation/value square, hue bar, alpha bar and the RGBA sliders. Edits are live and join the undo history. Self-test hook: `NUVIA_EDITOR_COLORPICK=<node name>`. Dragging in the picker was not exercised with a real mouse (only the drawing and the hex field are verified).

## Dragging properties into the script

Drag the name of a property in the Inspector (Position, Rotation, Scale, Z index, Size, Color, Name...) onto the code: it writes the code that reads it. In the script of the selected node you get `position`; in another node's script `$Player.position`; with Ctrl it also declares `@ready var player = $Player` and writes `player.position`. Only properties the node really has (and scripts can see) start a drag; labels that are checkboxes or buttons are not draggable yet. A real mouse drag was not exercised: the drop code and the label hit-areas were checked with a self-test (`NUVIA_EDITOR_PROPDROP=Node:prop[:ctrl]`).

## Editing several nodes at once

With several nodes selected (Ctrl/Shift+click in the tree) the Inspector shows the last one you clicked and a note "N nodes selected". Whatever you change there is copied to all of them: Visible, Position, Rotation, Scale, Z index, Size, Color, layers, body settings, font size, etc. For Vec2/Vec3 only the component you edited is copied (changing X leaves each node's Y alone). Name, script, texture path and text fields are not copied. Self-test: `NUVIA_EDITOR_MULTIEDIT=A,B`. Verified with that hook (position X and Z index copied, Y kept); editing with a real mouse was not exercised.

## Search in files

`Ctrl+Shift+F` (or Edit > Search in files...) opens the search window in text mode: type `#` and the text (2+ letters, case-insensitive) to list every line of every `.ks`, `.nscn`, `.nlf`, `.nuvia`, `.md` and `.txt` file that contains it (up to 200). Open scripts are searched from their buffer, so unsaved edits count. Enter or a click opens the file and jumps to the line (scripts); scene and text files just open. Verified: the results list (screenshot); the jump itself was not exercised with a real click.

## Breadcrumbs

A thin strip above the viewport. In the 2D/3D tab it shows the path of the selected node (`Main > Ground > Shape`); click a name to select that ancestor. In the Script tab it shows the file and the function around the cursor (`main.ks > func crate`); click the function to jump to its line. Verified by screenshot (script tab, scene tab with the root selected); clicks and a deep node path were not exercised with a real mouse.

Traditional Chinese (`zh-TW`, "繁體中文") uses `NotoSansTC.ttf` (`nuvia fonts install tc`, ~12 MB). It is the simplified table converted by a character and term map (檔案, 儲存, 設定, 專案, 選單...) and then used as is: it is machine-made and unreviewed, with Taiwan wording. A system set to zh-TW, zh-HK, zh-MO or zh-Hant picks it automatically. The `nuvia fonts install tc` download itself has not been run (the font was fetched by hand for development).

## Debugger

Breakpoints in the script gutter (click or F9), a **Debug** tab in the console with the call stack and variables, and F8/F10/F11 to continue or step. See [DEBUGGER.md](DEBUGGER.md).

## Undo history

Undo/redo keep, for each step, only the lines of the scene file that changed (`engine/textdiff.odin`), so big scenes cost almost nothing per step and the history holds 500 steps.
