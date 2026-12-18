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
| Files | `.nscn` abre la escena, `.ks` abre el editor de código, imagen asigna textura al Sprite2D elegido, `.ttf` asigna fuente al Label elegido |
| Console | Salida (`print`, errores) del juego lanzado con Play |

## Herramientas del viewport

| Tecla | Herramienta | Modificadores |
|---|---|---|
| `W` | Move (con gizmo de ejes) | Ctrl = snap 8 px |
| `E` | Rotate (círculo) | Shift = snap 15° |
| `R` | Scale (esquinas) | — |
| `B` | Paint (TileMap seleccionado, ver TILEMAP.md) | Shift = borrar |

Flechas = empujar el nodo seleccionado.

## Editor de código (pestaña Script)

Resaltado de sintaxis KScript, números de línea, auto-indentado, Tab/Shift+Tab, selección, portapapeles, deshacer/rehacer propio, y comprobación de sintaxis en vivo (la línea con error se marca y el mensaje aparece en la barra de estado). `Ctrl+S` guarda el script.

## Atajos

`Ctrl+S` guardar, `Ctrl+Z` / `Ctrl+Y` deshacer/rehacer, `Ctrl+D` duplicar, `Supr` borrar, `F5` jugar, `F` encuadrar, `W/E/R` herramientas.

El editor no ejecuta scripts: **Play** lanza el juego en otro proceso (`nuvia run <proyecto> --scene <escena>`), con la salida en `<proyecto>/.nuvia/play.log`.

## Limitaciones actuales

UI en inglés y solo ASCII; sin tests automáticos de UI (se probó con ratón/teclado simulados, ver arriba); el editor de código no tiene búsqueda ni autocompletado.
