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

## Atajos

`Ctrl+S` guardar, `Ctrl+Z` / `Ctrl+Y` deshacer/rehacer, `Ctrl+D` duplicar, `Supr` borrar, `F5` jugar, `F` encuadrar, `W/E/R` herramientas.

El editor no ejecuta scripts: **Play** lanza el juego en otro proceso (`nuvia run <proyecto> --scene <escena>`), con la salida en `<proyecto>/.nuvia/play.log`.

## Limitaciones actuales

UI en inglés; sin tests automáticos de UI (se probó con ratón simulado y capturas: variables `NUVIA_EDITOR_SHOT[_FRAMES]`, `NUVIA_EDITOR_SCRIPT`, `NUVIA_EDITOR_MOUSE` guardan una captura de la ventana del editor y salen); el editor de código no tiene búsqueda ni autocompletado. El diagnóstico es heurístico: puede avisar de cosas que en runtime funcionan (propiedades dinámicas) o no detectar errores de tipo.
