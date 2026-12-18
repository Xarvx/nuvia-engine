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

## Tipos
`int` (64 bit), `float`, `bool`, `String`, `Vec2`, `Vec3` (3D, ver 3D.md), `Array`, `Dict` (claves String), `null`, nodos.
`int/int` = división entera. `"%d %s %.2f" % [a, b, c]` formatea. `Color("#rrggbb")`/`Color(r,g,b,a)`.

## Control de flujo
`if/elif/else`, `while`, `for i in range(n)`, `for k in dict`, `match x:` con `_` comodín, `break`, `continue`, `pass`, `a if c else b`.

## Ciclo de vida
`_ready()`, `_process(delta)`, `_physics_process(delta)` (60 Hz), `_exit_tree()`.

## Nodos (API actual)
Propiedades: `name, parent, visible, text, font, font_size, align, position, global_position, rotation, rotation_degrees, scale, z_index, size, color, centered, zoom, texture(set)`.
Métodos: `get_node(path), get_parent(), get_children(), add_child(n), remove_child(n), queue_free(), translate(v), rotate(r), look_at(p)`.
### Label (texto)
`text`, `font` (ruta a `.ttf` del proyecto; vacío = fuente integrada), `font_size` (px), `align` (`"left"|"center"|"right"`), `color`, `size` (ancho de caja para alinear; 0 = ajustar al texto), `text_size` (solo lectura).
La fuente integrada es ASCII y tosca (acentos se pliegan: á→a); para juegos reales incluye un `.ttf` (cubre Latin-1: español completo).
Llamadas sin objeto (`get_node("X")`) se resuelven contra el nodo dueño del script.

Crear: `var n = ColorRect.new()`. Escenas: `Game.instantiate("enemy.nscn")`, `Game.change_scene("level2.nscn")`.

## Globales
`Input` (`is_action_pressed/just_pressed/just_released`, `is_key_pressed("A")`, `get_axis`, `get_vector`, `mouse_position`, `is_mouse_button_pressed`, táctil: `touch_count`, `is_touch_down(i)`, `is_touch_just_pressed(i)`, `is_touch_just_released(i)`, `get_touch_position(i)`; nodos `Joystick`/`TouchButton`, ver INPUT.md), `Flux` (líneas de tiempo de animación, ver FLUX.md), `Game` (`quit()`, `time`, `fps`, `screen_size`, `root`, `gc_collect()`, `gc_objects`, `gc_collections`). La memoria de arrays, dicts, strings y demás valores la gestiona un recolector automático (ver GC.md); no hay que liberar nada a mano.
Acciones por defecto: `ui_left/right/up/down` (flechas + WASD), `ui_accept`, `ui_cancel` (Esc / botón Atrás de Android), `click` (ratón o primer dedo; `just_pressed/just_released` solo en el fotograma del cambio).
Funciones: `print str int float bool typeof len range abs sign min max clamp lerp sqrt sin cos tan atan2 floor ceil round pow deg_to_rad rad_to_deg randf randi randf_range randi_range Vec2 Color push_error assert`. Constantes: `PI TAU INF`.

## Errores
Errores de sintaxis => el script no carga (con `archivo:línea`). Errores de runtime => se registran y el frame continúa.
