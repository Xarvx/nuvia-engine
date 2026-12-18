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

## Límites actuales

- Sólo AABB; sin círculos/polígonos, sin capas/máscaras.
- `CharacterBody2D` sólo colisiona con `StaticBody2D` (no entre personajes).
- Un movimiento por frame mayor que el grosor de un sólido puede atravesarlo (sin barrido continuo).
- Verificado en ejecución con `examples/platformer` (suelo, pared, moneda con `body_entered`; `body_exited` probado con una variante). Sin tests automáticos.
