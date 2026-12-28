# TileMap

Rejilla de baldosas tomadas de una hoja de tiles. Un tile `id` es la celda `id` de la hoja (por filas, celdas de `tile_size` píxeles). Las celdas son dispersas y admiten coordenadas negativas; `-1` o ausente = vacío. Se dibuja en una sola llamada por TileMap.

```
[TileMap] Level
    position = Vec2(-160, -80)
    texture = "tiles.png"
    tile_size = Vec2(16, 16)            # 16x16 por defecto
    solid_tiles = "0,1,2"               # ids sólidos (Walker2D y cuerpos)
    map_offset = Vec2(0, 0)             # celda de la primera fila/columna de `map`
    map = "-1,-1,2|1,1,1"               # filas separadas por '|', celdas por ','
```

Sin `texture` se dibujan cuadrados de color plano por id (útil para prototipar).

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

Selecciona el TileMap y usa la herramienta **Paint** (botón o tecla `B`): clic/arrastrar coloca el "Paint tile" del inspector; **Shift+clic** borra. Se dibuja la cuadrícula mientras pintas. Inspector: Tileset (o clic en una imagen de Files), Tile size, Solid ids (Enter), Paint tile. Al guardar, `map` se escribe recortado a los límites usados y `map_offset` guarda la esquina.

## Estado

Verificado en Windows (`examples/tilemap`): dibujo con los ids correctos (captura), suelo y muro de tiles sólidos, `set_cell/get_cell/world_to_map`, pintado y guardado desde el editor con recarga correcta. Límites: sin selector visual de tiles (se elige el id numérico), sin capas, sin autotiling, sin culling (un TileMap enorme se dibuja entero).
