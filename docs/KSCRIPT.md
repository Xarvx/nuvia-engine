# KScript

Lenguaje de scripting de Nuvia. Sintaxis tipo Python, modelo de objetos tipo GDScript/Godot.

```gdscript
extends Node2D            # clase base nativa (opcional)

signal hit(damage)        # señal
const MAX_HP: int = 100
var hp: int = MAX_HP      # tipado opcional, verificado en runtime
var pos := Vec2(1, 2)     # `:=` infiere

func take(d: int = 1) -> int:
    hp -= d
    hit.emit(d)
    return hp
```

## Anotaciones y atajo de ruta (`@ready`, `@export`, `$`)
- `$Hijo` equivale a `get_node("Hijo")`; `$Pivot/Caja` baja más; `$"Mi nodo"` (con comillas) admite espacios; `$../Hermano` sube. (`$A/b` se lee como ruta; para dividir un nodo por algo escribe `$A / b` con espacios o usa `get_node`.)
- `@ready var caja = $Pivot/Caja`: el inicializador se evalúa **cuando el nodo y sus hijos existen**, justo antes de `_ready` (para las variables normales corre al adjuntar el script, cuando los hijos aún no están). Se puede combinar con tipo: `@ready var etiqueta: Label = $Titulo`.
- `@export var velocidad: float = 40.0`: la variable aparece en el inspector (sección *Variables del script*), cada nodo puede fijar su valor y se guarda en la escena como una línea más (`velocidad = 90.0`). El valor del `.nscn` sustituye al del script antes de `_ready`; el tipo declarado se comprueba al asignar.
- Cualquier otra `@nombre` es un error (`unknown annotation`). Ejemplo: `examples/exports`. En el editor, arrastra un nodo del árbol al script: suelta = `$Ruta` en el cursor; con **Ctrl** también declara `@ready var nombre = $Ruta`; con **Ctrl+Mayús** declara `@export var nombre_path: String = "Ruta"`.

## Tipos
`int` (64 bit), `float`, `bool`, `String`, `Vec2`, `Vec3` (3D, ver 3D.md), `Array`, `Dict` (claves String), `null`, nodos.
`int/int` = división entera. `"%d %s %.2f" % [a, b, c]` formatea (`%5d` reserva 5 caracteres, `%-5s` rellena por la derecha, `%02d` rellena con ceros). `Color("#rrggbb")`/`Color(r,g,b,a)`.

## Control de flujo
`if/elif/else`, `while`, `for i in range(n)`, `for k in dict`, `match x:` con `_` comodín, `break`, `continue`, `pass`, `a if c else b`.

## Ciclo de vida
`_ready()`, `_process(delta)`, `_physics_process(delta)` (60 Hz), `_exit_tree()`.

## Nodos (API actual)
Propiedades: `name, parent, visible, text, font, font_size, align, position, global_position, rotation, scale, z_index, size, color, centered, zoom, texture(set)`.
Métodos: `get_node(path), get_parent(), get_children(), add_child(n), remove_child(n), queue_free(), translate(v), rotate(grados), look_at(p)`.
Los ángulos van en **grados**: `rotation`, `rotate()`, `Vec2.angle()` y `Vec2.rotated()`. Sólo `sin`, `cos`, `tan` y `atan2` usan radianes
(`cos(deg_to_rad(rotation))`).
### Label (texto)
`text`, `font` (ruta a `.ttf` del proyecto; vacío = fuente integrada), `font_size` (px), `align` (`"left"|"center"|"right"`), `color`, `size` (ancho de caja para alinear; 0 = ajustar al texto), `text_size` (solo lectura).
La fuente integrada es ASCII y tosca (acentos se pliegan: á→a); para juegos reales incluye un `.ttf` (cubre Latin-1: español completo).
Llamadas sin objeto (`get_node("X")`) se resuelven contra el nodo dueño del script.

Crear: `var n = ColorRect.new()`. Escenas: `Game.instantiate("enemy.nscn")`, `Game.change_scene("level2.nscn")`.

## Globales
`Input` (`is_action_pressed/just_pressed/just_released`, `is_key_pressed("A")`, `get_axis`, `get_vector`, `mouse_position`, `is_mouse_button_pressed`, táctil: `touch_count`, `is_touch_down(i)`, `is_touch_just_pressed(i)`, `is_touch_just_released(i)`, `get_touch_position(i)`; nodos `Joystick`/`TouchButton`, ver INPUT.md), `Flux` (líneas de tiempo de animación, ver FLUX.md), `Save` (guardar partidas, ver SAVE.md), `Game` (`quit()`, `paused` (ver SAVE.md), `time`, `fps`, `screen_size`, `root`, `gc_collect()`, `gc_objects`, `gc_collections`). La memoria de arrays, dicts, strings y demás valores la gestiona un recolector automático (ver GC.md); no hay que liberar nada a mano.
Acciones por defecto: `ui_left/right/up/down` (flechas + WASD), `ui_accept`, `ui_cancel` (Esc / botón Atrás de Android), `click` (ratón o primer dedo; `just_pressed/just_released` solo en el fotograma del cambio).
Funciones: `print str int float bool typeof len range abs sign min max clamp lerp sqrt sin cos tan atan2 floor ceil round pow deg_to_rad rad_to_deg randf randi randf_range randi_range Vec2 Color push_error assert`. Constantes: `PI TAU INF`.

## Errores
Errores de sintaxis => el script no carga (con `archivo:línea`). Errores de runtime => se registran y el frame continúa.

## `Nuvia`

Datos de solo lectura del motor y del juego en marcha: `Nuvia.version`, `Nuvia.platform` ("windows" | "linux" | "macos" | "android" | "other"), `Nuvia.project_name`, `Nuvia.fps`, `Nuvia.is_editor`. El nombre es corto y propio del motor para no reservar palabras comunes como `Globals` o `Config`; las variables globales del proyecto irán por autoloads con el nombre que elija cada desarrollador (ver `docs/EDITOR_PLAN.md`).
