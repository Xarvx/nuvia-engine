# Colisiones 2D

Cajas alineadas a los ejes (AABB). Un cuerpo posee los `CollisionShape2D` que son **hijos directos** suyos.

| Nodo | Función |
|---|---|
| `CollisionShape2D` | Rectángulo `size` (por defecto 32x32) centrado en su origen y escalado por la escala global. **La rotación se ignora.** |
| `StaticBody2D` | Sólido que no se mueve. |
| `CharacterBody2D` | Tiene `velocity`; `move_and_slide()` lo mueve y desliza contra los `StaticBody2D`. |
| `Area2D` | Detecta cuerpos solapados. |

## API KScript

```
extends CharacterBody2D

func _physics_process(delta):
    velocity.y += 1400.0 * delta
    velocity.x = Input.get_axis("ui_left", "ui_right") * 220.0
    if is_on_floor() and Input.is_action_just_pressed("ui_accept"):
        velocity.y = -520.0
    move_and_slide()
```

- `velocity: Vec2` (lectura/escritura).
- `move_and_slide() -> bool`: mueve `velocity` × paso fijo (1/60 s; llamarlo desde `_physics_process`). Se resuelve eje por eje (X, luego Y); al chocar se anula esa componente de `velocity`. Devuelve `true` si hubo colisión.
- `is_on_floor()`, `is_on_wall()`, `is_on_ceiling()` (válidos tras `move_and_slide`).
- `Area2D`: `get_overlapping_bodies() -> Array`, `overlaps_body(nodo) -> bool` (sondeo).
- Señales de `Area2D`: `body_entered(body)` y `body_exited(body)`, emitidas tras cada paso de física. Se conectan con `connect` desde el propio script o desde otro:

```
extends Area2D

func _ready():
    body_entered.connect(self.on_body_entered)

func on_body_entered(body):
    print("coin picked by ", body.name)
    queue_free()
```

  Si el cuerpo se libera estando dentro, se emite `body_exited` con su nodo ya liberado.

## Cuerpos físicos con Box2D (Physics2D)

Desde la v0.2 la física de objetos usa [Box2D](https://box2d.org) 3.2 (`engine/physics2d.odin`). Igual que en 3D, **no hay nodos
"cuerpo" y "forma" separados**: un `ColorRect`, `Sprite2D` o `AnimatedSprite2D` con `body` distinto de `"none"` *es* el cuerpo,
y su forma sale de su `size`. Ejemplo: `examples/physics2d`.

| Propiedad | Qué hace |
|---|---|
| `body` | `"none"` (por defecto), `"static"`, `"dynamic"` (lo mueve la física), `"kinematic"` (lo mueves tú y empuja). |
| `shape` | `"box"` (por defecto) o `"circle"` (un `ColorRect` circular se dibuja como disco). |
| `mass`, `friction`, `bounce` | Masa (1), rozamiento (0.5), rebote 0..1 (0). |
| `gravity_scale` | Multiplica la gravedad (1). |
| `lock_rotation` | `true` = nunca rota. |
| `velocity`, `spin` | Velocidad lineal (Vec2, px/s) y angular (rad/s), lectura y escritura. |

`push(impulso)` da un empujón. Los cuerpos giran con su nodo (`rotation` en radianes) y moverlos con `position = ...` los
**teletransporta**. Las unidades son píxeles (1 m = 100 px, gravedad por defecto `(0, 980)`).

Lo demás sólido participa para que los cuerpos dinámicos choquen con ello: `StaticBody2D` (con sus `CollisionShape2D`, ahora
con rotación), los **tiles sólidos** de un `TileMap` y los `CharacterBody2D` (cuerpo cinemático: empujan y sirven de suelo).
`move_and_slide` también va sobre Box2D (ver abajo): el personaje es una cápsula que desliza por suelos, paredes, rampas y tiles, se apoya
en cajas y **empuja** los cuerpos dinámicos contra los que camina. Un personaje no es empujado por ellos.
Un `Area2D` también detecta cuerpos dinámicos/cinemáticos (por su caja, sin rotación).

Señales: un cuerpo emite `touched(otro)` y `untouched(otro)`.

```
var bola = ColorRect.new()
bola.size = Vec2(30, 30)
bola.shape = "circle"
bola.body = "dynamic"
bola.bounce = 0.6
add_child(bola)
bola.touched.connect(self.on_touch)
```

Global `Physics2D`: `gravity` (Vec2), `available`, `raycast(desde, hasta)` -> `null` o `{position, normal, distance, node}`.

Box2D sólo se pone en marcha si la escena tiene algún cuerpo (`body`): los juegos que no los usan no pagan nada. Las librerías:
Windows y macOS vienen con Odin; Linux y Android se compilan una vez (`tools/box2d/README.md`).
**Verificado en Windows** (rebote, apilado, rampas giradas, tiles, personaje empujando una caja, rayos, señales, Area2D).
Android: la plantilla compila y enlaza con Box2D; sin ejecutar en dispositivo. Pendiente: juntas, círculos/polígonos en
`StaticBody2D`, capas y máscaras, y migrar `move_and_slide` a Box2D.

## move_and_slide sobre Box2D

`CharacterBody2D.move_and_slide()` usa el *mover* de Box2D: el personaje es una **cápsula** ajustada a sus `CollisionShape2D`
(radio = la mitad del lado más corto; una caja cuadrada se comporta como círculo), que se lanza y desliza contra todo lo sólido.
Consecuencias: **las rampas se suben y bajan** solas (`StaticBody2D` rotado), las esquinas son suaves, y `velocity` queda
recortada por lo que toca. `is_on_floor/is_on_wall/is_on_ceiling` salen de las normales de contacto (suelo: normal hacia arriba).
Ejemplo jugable con rampa, cajas y bola: `examples/slopes` (joystick + botón JUMP).
La geometría se sincroniza al empezar cada paso físico: un `StaticBody2D` añadido durante un `_physics_process` cuenta desde el siguiente.
**Verificado en Windows** (aterrizar, pared, rampa de 23 grados, empujar caja, tiles, platformer/tilemap/touch/gamepad).

## Límites del antiguo solucionador AABB (ya no se usa para personajes)

- Sólo AABB; sin círculos/polígonos, sin capas/máscaras.
- `CharacterBody2D` sólo colisiona con `StaticBody2D` (no entre personajes).
- Un movimiento por frame mayor que el grosor de un sólido puede atravesarlo (sin barrido continuo).
- Verificado en ejecución con `examples/platformer` (suelo, pared, moneda con `body_entered`; `body_exited` probado con una variante). Sin tests automáticos.
