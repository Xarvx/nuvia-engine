# TileMap

Rejilla de baldosas tomadas de una hoja de tiles. Un tile `id` es la celda `id` de la hoja (por filas, celdas de `tile_size` píxeles). Las celdas son dispersas y admiten coordenadas negativas; `-1` o ausente = vacío. Solo se dibujan las casillas que asoman en la pantalla: el tamaño del mapa no importa.

```
[TileMap] Level
    position = Vec2(-160, -80)
    texture = "tiles.png"
    tile_size = Vec2(16, 16)            # 16x16 por defecto
    solid_tiles = "0,1,2"               # ids sólidos (Walker2D y cuerpos)
    map_offset = Vec2(0, 0)             # celda de la primera fila/columna de `map`
    map = "-1,-1,2|1,1,1"               # filas separadas por '|', celdas por ','
```

Las baldosas van pegadas unas a otras en la hoja, sin separación: ni la cámara ni el zoom enseñan un trozo de la de al lado.

Sin `texture` se dibujan cuadrados de color plano por id (útil para prototipar).

Una baldosa que la hoja no tiene (`set_cell(0, 0, 99)` con una hoja de 8, o una `tile_size` que no es la de la imagen) no se dibuja, y se dice una vez por mapa cuál es y cuántas hay; las demás se ven igual. `nuvia check` también lo dice de las que hay en las escenas.

## API KScript

| Miembro | Descripción |
|---|---|
| `set_cell(x, y, id)` / `erase_cell(x, y)` / `clear()` | Edita celdas (enteros). |
| `get_cell(x, y) -> int` | Id de la celda, `-1` si está vacía. |
| `world_to_map(Vec2) -> Vec2` | Posición del mundo → celda (valores enteros). |
| `local_to_map(Vec2)` / `map_to_local(Vec2)` | Local ↔ celda (`map_to_local` devuelve el centro). |
| `tile_size`, `solid_tiles`, `map`, `modulate` | Propiedades. |

## Colisiones

Los tiles de `solid_tiles` bloquean a los `Walker2D` y a los cuerpos igual que una `Shape2D` con `body = "static"` (ver PHYSICS.md). Son sólidos donde se ven, también con el mapa girado, escalado o reflejado. Cambiar una celda con `set_cell` solo toca las piezas que la rodean. Una `Zone2D` no detecta tiles.

## Editor

Al seleccionar un TileMap, el inspector enseña su hoja de tiles:

| En la hoja | |
|---|---|
| Clic en un tile | Lo toma para pintar y pasa a la herramienta **Paint** |
| Clic derecho | Lo hace sólido, o deja de serlo (los sólidos llevan una marca en la esquina) |

Y en la vista, con la herramienta **Paint** (`B`):

| En la vista | |
|---|---|
| Clic, o arrastrar | Coloca el tile elegido (se ve en la casilla antes de ponerlo) |
| **Shift** + clic, o arrastrar | Borra |
| **Ctrl** + clic | Toma el tile que hay en esa casilla |

También se puede escribir su número en *Paint tile*. Sin `texture`, la hoja son los colores de los primeros tiles. Si pones el candado al mapa (en el árbol), no se pinta. Al guardar, `map` se escribe recortado a lo que se usa y `map_offset` guarda la esquina.

## Estado

Verificado en Windows (`examples/tilemap`): dibujo con los ids correctos (captura), suelo y muro de tiles sólidos, `set_cell/get_cell/world_to_map`, pintado y guardado desde el editor con recarga correcta (`tests/editor/tiles.hand`). Límites: sin capas (usa un TileMap por capa), sin autotiling.
