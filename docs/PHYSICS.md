# Colisiones 2D

Cajas, círculos y polígonos. Un cuerpo posee los `CollisionShape2D` que son **hijos directos** suyos.

| Nodo | Función |
|---|---|
| `CollisionShape2D` | La forma: `shape` = `"box"`, `"circle"` o `"polygon"` (ver «Formas»). |
| `StaticBody2D` | Sólido que no se mueve. |
| `CharacterBody2D` | Tiene `velocity`; `move_and_slide()` lo mueve y desliza contra los `StaticBody2D`. |
| `Area2D` | Detecta cuerpos solapados. |

## Formas

| `shape` | Se define con | Notas |
|---|---|---|
| `"box"` (por defecto) | `size` (32x32), centrada en su origen | Gira en `StaticBody2D`; en áreas y personajes cuenta su rectángulo sin girar. |
| `"circle"` | el lado mayor de `size` es el diámetro | Con escala desigual sigue siendo un círculo. |
| `"polygon"` | `points`: lista de `Vec2` alrededor de su origen (hasta 256) | Puede tener entrantes; sus líneas no pueden cruzarse. Con menos de 3 puntos vale la caja `size`. |

`color` (transparente por defecto) hace que la forma también se dibuje. Los polígonos con entrantes o más de 8 puntos se parten en
triángulos (`engine/shapes2d.odin`); si las líneas se cruzan, el motor avisa una vez y usa los triángulos que pudo sacar.

```
var rampa = CollisionShape2D.new()
rampa.shape = "polygon"
rampa.points = [Vec2(0, 0), Vec2(200, 80), Vec2(0, 80)]
rampa.color = "#4f7a5b"
suelo.add_child(rampa)
```

`points` devuelve una copia: para cambiar un punto, modifica la lista y vuelve a asignarla. En el editor, arrastra los puntos del
polígono seleccionado; Ctrl+clic en un borde añade uno y Ctrl+clic en un punto lo quita. Un `Area2D` con círculos o polígonos
comprueba la forma exacta. Un `CharacterBody2D` sigue siendo una cápsula ajustada al rectángulo que envuelve sus formas.
Ejemplo: `examples/shapes2d` (colinas, un cuenco, una zona circular y una cuerda que se rompe).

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
Android: la plantilla compila y enlaza con Box2D; sin ejecutar en dispositivo.

## Capas y máscaras (2D)

Cada cuerpo 2D (`body` ≠ none, `StaticBody2D`, `CharacterBody2D`, `TileMap`) tiene **`layer`** (lo que *es*, por defecto la capa 1) y
**`mask`** (con qué choca, por defecto todas). Son 32 capas; se asignan con un entero (bit 0 = capa 1, `-1` = todas) o con una lista
de números de capa, más legible:

```
enemigo.layer = [3]            # soy de la capa 3
enemigo.mask = [1, 2]          # sólo choco con las capas 1 y 2
jugador.mask = -1              # con todo
enemigo.layer = "enemies"      # por nombre
enemigo.mask = ["ground", 2]   # nombres y números mezclados
```

Regla: dos cuerpos chocan cuando **la máscara de cada uno incluye la capa del otro** (como Box2D; en Godot basta con una). Un
`CharacterBody2D` sólo mira su propia `mask` para `move_and_slide`. Un `Area2D` detecta los cuerpos cuya capa esté en su `mask`.
`Physics2D.raycast(desde, hasta, mascara)` acepta una máscara opcional. Cambiar `layer`/`mask` en marcha vale desde el siguiente paso.
En el editor: sección «Collision layers» del inspector (32 casillas, la primera es la capa 1).
Los **nombres** se ponen en Ajustes del proyecto > Física o en `project.nuvia` (`layer.1 = "ground"`). Al leer `layer` siempre sale el
entero, y las escenas guardan números: renombrar una capa no rompe escenas, pero sí los scripts que usen el nombre viejo.
**Verificado en Windows** (caer a través de otra capa, máscara de un solo lado, personaje que atraviesa una caja, rayos con máscara).
Pendiente: capas en 3D.

## Juntas (Joint2D)

`Joint2D` ata dos cuerpos con una junta de Box2D (`engine/joint2d.odin`). Su **posición** (y rotación) es el ancla. Ejemplo
completo: `examples/joints` (péndulo, cuerda, muelle, ascensor con motor, puente de tablones, coche con suspensión).

| `type` | Qué hace |
|---|---|
| `"pin"` | Bisagra alrededor del ancla (puertas, ruedas, péndulos). `limit` = ángulos (rad); `motor_speed` = rad/s. |
| `"spring"` | Muelle entre los **centros** de ambos cuerpos. `length` (reposo), `hertz` (rigidez, 0 = 4), `damping`. |
| `"rope"` | Cuerda: los centros pueden acercarse pero no alejarse más de `length`. |
| `"slider"` | `a` desliza por el eje x de la junta (gírala para cambiar el eje). `limit` en píxeles; `motor_speed` px/s. |
| `"weld"` | Pega ambos cuerpos (`hertz` > 0 = algo elástico). |
| `"wheel"` | Como slider con una rueda que gira libre y muelle de suspensión (`hertz`, `damping`); `motor_speed` = rad/s de la rueda. |

`a` es el cuerpo que se mueve y `b` aquello de lo que cuelga; **`b` vacío = el mundo**. Ambos son rutas relativas a la junta
(`"../Puerta"`) hacia nodos con `body` (o `StaticBody2D`/`CharacterBody2D`). Otras propiedades: `collide` (los dos cuerpos
pueden chocar entre sí; por defecto no), `limit` (Vec2 min/max; `min >= max` = sin límite), `motor_speed` y `motor_force`
(0 = todo lo fuerte que haga falta). `length` 0 = la distancia que haya al crearse la junta.

Lectura: `active` (la junta existe), `angle` (pin/wheel, radianes respecto a la pose inicial), `offset` (slider/wheel, píxeles) y
`stretch` (longitud actual de spring/rope). `motor_speed` se puede cambiar cada frame; cambiar cualquier otra propiedad
**recrea** la junta. El ancla se lee al crearla: mover el `Joint2D` después no la mueve. Si `a`/`b` no son cuerpos, el motor
avisa una vez por la consola y la junta queda inactiva. Si un cuerpo se reconstruye (cambias su `mass`, `shape`...), la junta
se recrea sola con el ancla original.

```
var puerta = get_node("Puerta")        # ColorRect con body = "dynamic"
var j = Joint2D.new()
j.type = "pin"
j.position = Vec2(120, 74)             # el gozne
j.a = "../Puerta"
j.limit = Vec2(-0.5, 1.2)
add_child(j)
```

**Romper una junta**: con `break_force` > 0 la junta se suelta cuando tira con más fuerza que esa y emite `snapped`. `force` dice cuánto
tira ahora mismo (masa × px/s²: un cuerpo de masa 1 colgado y quieto tira con 980), así que sirve para elegir el valor. `broken` dice si
se ha roto; `junta.broken = false` la vuelve a unir donde estén los cuerpos en ese momento.

**Verificado en Windows** (bisagra con límites, cuerda tensa, muelle, deslizador con límites y motor, weld, puente de 8 tablones
con cajas, coche con ruedas motrices) y en el smoke test del CI (cuerda) de Windows/Linux/macOS; sin probar en dispositivos.

## move_and_slide sobre Box2D

`CharacterBody2D.move_and_slide()` usa el *mover* de Box2D: el personaje es una **cápsula** ajustada a sus `CollisionShape2D`
(radio = la mitad del lado más corto; una caja cuadrada se comporta como círculo), que se lanza y desliza contra todo lo sólido.
Consecuencias: **las rampas se suben y bajan** solas (`StaticBody2D` rotado), las esquinas son suaves, y `velocity` queda
recortada por lo que toca. `is_on_floor/is_on_wall/is_on_ceiling` salen de las normales de contacto (suelo: normal hacia arriba).
Ejemplo jugable con rampa, cajas y bola: `examples/slopes` (joystick + botón JUMP).
La geometría se sincroniza al empezar cada paso físico: un `StaticBody2D` añadido durante un `_physics_process` cuenta desde el siguiente.
**Verificado en Windows** (aterrizar, pared, rampa de 23 grados, empujar caja, tiles, platformer/tilemap/touch/gamepad).

## Pendiente

Romper juntas por torque, y probar formas y juntas rompibles en Linux, macOS y Android (verificadas sólo en Windows).

## Límites del antiguo solucionador AABB (ya no se usa para personajes)

- Sólo AABB; sin círculos/polígonos, sin capas/máscaras.
- `CharacterBody2D` sólo colisiona con `StaticBody2D` (no entre personajes).
- Un movimiento por frame mayor que el grosor de un sólido puede atravesarlo (sin barrido continuo).
- Verificado en ejecución con `examples/platformer` (suelo, pared, moneda con `body_entered`; `body_exited` probado con una variante). Sin tests automáticos.
