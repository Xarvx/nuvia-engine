# Física 2D

Sobre [Box2D](https://box2d.org) 3.2 (`engine/physics2d.odin`). Mismo modelo y mismos nombres que la [física 3D](PHYSICS3D.md):
**no hay nodos "cuerpo" y "forma" separados**. Un nodo con `body` *es* el cuerpo, y su forma sale de su `shape` y `size`.

| 2D | 3D | Qué es |
|---|---|---|
| `Shape2D` | `Mesh3D` | Una forma con color; con `body` es sólida. |
| `Walker2D` | `Walker3D` | El personaje: le das `velocity`, él camina. |
| `Zone2D` | `Zone3D` | Una zona invisible que sabe qué hay dentro. |
| `Joint2D` | `Joint3D` | Ata dos cuerpos. |
| `Physics2D` | `Physics3D` | Global: `gravity`, `raycast`, `available`. |

Los ángulos van en **grados** en los dos. Diferencias a propósito: en 2D las unidades son píxeles (1 m = 100 px, gravedad
`(0, 980)`) y la y crece hacia abajo salvo con `y_axis = up`. Sólo en 2D: los polígonos y la junta `wheel`. Sólo en 3D: los modelos y
la junta `ball`.

## Shape2D y los demás cuerpos

`ColorRect`, `Sprite2D` y `AnimatedSprite2D` también admiten `body`. Ejemplo: `examples/physics2d`.

| Propiedad | Qué hace |
|---|---|
| `body` | `"none"` (por defecto), `"static"` (suelo, paredes), `"dynamic"` (lo mueve la física), `"kinematic"` (lo mueves tú y empuja a los demás). |
| `shape` | `"box"` (por defecto), `"circle"` (el lado mayor de `size` es el diámetro) o, sólo en `Shape2D` y `Zone2D`, `"polygon"`. |
| `size` | Tamaño (32x32). `Shape2D` está centrada en su posición; un `ColorRect` crece desde ella. |
| `points` | Esquinas del polígono: lista de `Vec2` alrededor de su posición (hasta 256). |
| `mass`, `friction`, `bounce` | Masa (1), rozamiento (0.5) y rebote 0..1 (0). |
| `gravity_scale` | Multiplica la gravedad (1). |
| `lock_rotation` | `true` = nunca gira. |
| `velocity`, `spin` | Velocidad (Vec2) y giro (grados por segundo), se leen y se escriben. |

`push(impulso)` da un empujón instantáneo. Todo se puede cambiar en marcha (`size`, `shape`, `mass`, `body`...): el cuerpo sigue con la
velocidad que llevaba.

**Moverlos desde un script** (`position = ...`):
- `"dynamic"`: lo **teletransporta**, y le quita la velocidad.
- `"static"`: aparece allí, y lo que dormía encima o al lado se entera.
- `"kinematic"`: va hasta allí durante el siguiente paso empujando lo que encuentre. Si el salto es enorme (más de 4000 px por segundo,
  o 57 grados de golpe) se entiende que lo has puesto en otro sitio: aparece allí, sin arrastrar a nadie ni barrer el camino.

**Dentro de otros nodos.** Un cuerpo `"static"` o `"kinematic"` va con el nodo que lo contiene, con su escala, su giro y su reflejo, y es
sólido justo donde se ve. Uno `"dynamic"` vive en el mundo: si se mueve el nodo que lo contiene, él se queda donde está.

**Señales.** `touched(otro)` cuando empieza a tocar otro cuerpo y `untouched(otro)` cuando deja de tocarlo. El `Walker2D` también las
emite, y el cuerpo que toca se entera.
- Dos nodos son **una sola pareja**, aunque estén hechos de muchas piezas (un `TileMap`, un polígono con entrantes).
- Cada `touched` tiene su `untouched`, también cuando uno de los dos se va (`queue_free`, `remove_child`) o deja de ser un cuerpo. Solo
  al cambiar de escena no se avisa de nada.
- Cuando se oyen, todo está ya en su sitio: lo que el script haga ahí se queda hecho.

```
var suelo = Shape2D.new()
suelo.position = Vec2(480, 520)
suelo.size = Vec2(960, 40)
suelo.body = "static"
add_child(suelo)

var bola = Shape2D.new()
bola.shape = "circle"
bola.body = "dynamic"
bola.bounce = 0.6
add_child(bola)
bola.touched.connect(self.on_touch)
```

Una pared invisible: `color = "#00000000"`. Los tiles de `solid_tiles` de un `TileMap` también son sólidos.

**Polígonos.** Pueden tener entrantes; sus líneas no pueden cruzarse. Los que tienen entrantes o más de 8 puntos se parten en
triángulos (`engine/shapes2d.odin`); si las líneas se cruzan, el motor avisa una vez y usa los triángulos que pudo sacar. Desde
un script se cambian uno a uno, `$Rock.points[2] = Vec2(40, 0)`, o todos, `$Rock.points = [...]`. En el editor, arrastra los puntos del polígono
seleccionado; Ctrl+clic en un borde añade uno y Ctrl+clic en un punto lo quita. Ejemplo: `examples/shapes2d`.

## Walker2D: el personaje

Una cápsula con el origen **en los pies**. Tú pones `velocity.x`; la gravedad y el suelo los lleva el motor. Sube y baja rampas
pegado a ellas, resbala por las que son demasiado empinadas y **empuja** los cuerpos dinámicos contra los que camina. Ellos a él no: lo
que le cae encima o le lanzan rebota en él. Una pared `"kinematic"` que avanza sí lo aparta.

| Propiedad / método | |
|---|---|
| `velocity` | Vec2. Pon la x cada frame; la y la gestiona el motor. |
| `on_floor`, `on_wall`, `on_ceiling` | Qué toca, según el último paso de física (solo lectura). |
| `jump(velocidad)` | Salta si está en el suelo; devuelve si saltó. La velocidad es positiva: siempre es hacia arriba. |
| `radius`, `height` | Tamaño de la cápsula (16, 48). |
| `gravity` | Aceleración hacia abajo (1400). **`0` = juego visto desde arriba**: se mueve libre en los dos ejes. |
| `max_slope` | Pendiente máxima en grados (50). |

Lo que tiene bajo los pies lo lleva encima, se mueva o gire: una plataforma `"kinematic"` (también la que sube o baja deprisa) o un cuerpo
suelto, como un ascensor con motor. Si salta, conserva la velocidad de la plataforma: desde un ascensor que sube se llega más alto.

```
extends Walker2D

func _physics_process(delta):
    velocity.x = Input.get_axis("ui_left", "ui_right") * 220.0
    if Input.is_action_just_pressed("ui_accept"):
        jump(520)
```

No tiene dibujo: ponle un `Sprite2D` hijo (con el origen en los pies, súbelo media altura). La cápsula no gira ni se escala con el
nodo, así que puedes usar `scale.x = -1` para mirar al otro lado. El movimiento ocurre justo después de `_physics_process`, no hay que
llamar a nada. Ejemplos: `examples/platformer`, `examples/slopes`, `examples/tilemap`.

## Zone2D: zonas

Una forma invisible (`shape` y `size`, o `points`) que sabe qué hay dentro. Señales `body_entered(cuerpo)` y `body_exited(cuerpo)`, y
`overlapping()`, que devuelve la lista de lo que está dentro ahora. Ve cuerpos `"dynamic"` y `"kinematic"` y Walker2D (los estáticos
no) cuya capa esté en su `mask`. El test es exacto, también con círculos, polígonos y cajas giradas; lo que solo comparte borde con ella
está fuera. Como con `touched`, cada `body_entered` tiene su `body_exited`, también si el cuerpo o la zona se van del juego.

```
extends Zone2D

func _ready():
    body_entered.connect(self.on_enter)

func on_enter(body):
    print("moneda para ", body.name)
    queue_free()
```

## Physics2D (global)
- `Physics2D.gravity` (Vec2), se lee y se escribe. No afecta a los Walker2D, que llevan la suya.
- `Physics2D.raycast(desde, hasta, mascara = todas)` -> `null` o `{position, normal, distance, node}`. No ve el cuerpo en el que empieza,
  y ya cuenta con lo que el script acaba de poner, quitar o cambiar de capa.
- `Physics2D.near(donde, radio, mascara = todas)` -> lista de los cuerpos que tienen algo de ellos a esa distancia o menos, **el más cercano primero**.
  Para saber quién está al alcance, a quién coge una explosión o a quién apuntar. Cuentan todos los que tienen cuerpo (también los
  `"static"`, los `Walker2D` y los `TileMap`), y donde se ven. Con radio 0, lo que hay justo en ese punto.

```gdscript
for e in Physics2D.near(global_position, 90, "enemies"):
    e.hurt(10)
```
- `Physics2D.available`.

## Capas y máscaras (2D)

Cada cuerpo 2D (`body` ≠ none, `Walker2D`, `TileMap`) tiene **`layer`** (lo que *es*, por defecto la capa 1) y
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
`Walker2D` sólo mira su propia `mask` para decidir contra qué camina, y los personajes no chocan entre sí. Una `Zone2D` detecta los cuerpos cuya capa esté en su `mask`.
`Physics2D.raycast(desde, hasta, mascara)` y `Physics2D.near(donde, radio, mascara)` aceptan una máscara opcional. Cambiar `layer`/`mask` en marcha vale desde el siguiente paso.
En el editor: sección «Collision layers» del inspector (32 casillas, la primera es la capa 1).
Los **nombres** se ponen en Ajustes del proyecto > Física o en `project.nuvia` (`layer.1 = "ground"`). Al leer `layer` siempre sale el
entero, y las escenas guardan números: renombrar una capa no rompe escenas, pero sí los scripts que usen el nombre viejo.
**Verificado en Windows** (caer a través de otra capa, máscara de un solo lado, personaje que atraviesa una caja, rayos con máscara).
En 3D funcionan igual.

## Juntas (Joint2D)

`Joint2D` ata dos cuerpos con una junta de Box2D (`engine/joint2d.odin`). Su **posición** (y rotación) es el ancla. Ejemplo
completo: `examples/joints` (péndulo, cuerda, muelle, ascensor con motor, puente de tablones, coche con suspensión).

| `type` | Qué hace |
|---|---|
| `"pin"` | Bisagra alrededor del ancla (puertas, ruedas, péndulos). `limit` = ángulos en grados (hasta ±179); `motor_speed` = grados por segundo. |
| `"spring"` | Muelle entre los **centros** de ambos cuerpos. `length` (reposo), `hertz` (rigidez, 0 = 4), `damping`. |
| `"rope"` | Cuerda: los centros pueden acercarse pero no alejarse más de `length`. |
| `"slider"` | `a` desliza por el eje x de la junta (gírala para cambiar el eje). `limit` en píxeles; `motor_speed` px/s. |
| `"weld"` | Pega ambos cuerpos (`hertz` > 0 = algo elástico). |
| `"wheel"` | Como slider con una rueda que gira libre y muelle de suspensión (`hertz`, `damping`); `motor_speed` = grados por segundo de la rueda. |

`a` es el cuerpo que se mueve y `b` aquello de lo que cuelga; **`b` vacío = el mundo**. Ambos son rutas relativas a la junta
(`"../Puerta"`) hacia nodos con `body` (o un `Walker2D`). Otras propiedades: `collide` (los dos cuerpos
pueden chocar entre sí; por defecto no), `limit` (Vec2 min/max; `min >= max` = sin límite), `motor_speed` y `motor_force`.
`length` 0 = la distancia que haya al crearse la junta.

Un motor con `motor_force` 0 es todo lo fuerte que hace falta: cien veces lo que cuesta levantar los dos cuerpos. Más que de sobra, pero sin
atravesar lo que se le ponga delante; para cargas mayores, di tú la fuerza. Frena para parar justo en su `limit`.

Lectura: `active` (la junta existe), `angle` (pin/wheel, grados respecto a la pose inicial), `offset` (slider/wheel, píxeles) y
`stretch` (longitud actual de spring/rope). Todo se puede cambiar en marcha, cada frame si hace falta, sin soltar los cuerpos; solo
`type`, `a` y `b` los atan de nuevo, tal como estén en ese momento. El ancla se lee al atarlos: mover el `Joint2D` después no la mueve. Si
`a`/`b` no son cuerpos, el motor avisa una vez por la consola y la junta queda inactiva. Si uno deja de ser un cuerpo y vuelve a serlo,
queda atado igual que estaba.

```
var puerta = get_node("Puerta")        # ColorRect con body = "dynamic"
var j = Joint2D.new()
j.type = "pin"
j.position = Vec2(120, 74)             # el gozne
j.a = "../Puerta"
j.limit = Vec2(-30, 70)
add_child(j)
```

**Romper una junta**: con `break_force` > 0 la junta se suelta cuando tira con más fuerza que esa y emite `snapped`. `force` dice cuánto
tira ahora mismo (masa × px/s²: un cuerpo de masa 1 colgado y quieto tira con 980), así que sirve para elegir el valor. `broken` dice si
se ha roto; `junta.broken = false` la vuelve a unir donde estén los cuerpos en ese momento.

**Verificado en Windows** (bisagra con límites, cuerda tensa, muelle, deslizador con límites y motor, weld, puente de 8 tablones
con cajas, coche con ruedas motrices) y en el smoke test del CI (cuerda) de Windows/Linux/macOS; sin probar en dispositivos.

## Cómo funciona
Cada paso fijo (60 Hz, tras `_physics_process`), en el orden del árbol, para que el mismo juego haga siempre lo mismo:
1. Cada cuerpo se compara con su nodo, y Box2D se entera solo de lo que es distinto. Los cuerpos no se rehacen.
2. Caminan los `Walker2D`. Para ellos, lo que mueves tú está ya donde va a quedar después del paso.
3. Avanza Box2D y se copian las poses de los dinámicos a los nodos.
4. Se cuentan los contactos y se avisa a los scripts.

Box2D sólo se pone en marcha si la escena tiene algo sólido, y cada escena empieza con un mundo nuevo. En el editor la física no corre.

**Cuando algo no puede ser**: muchos cuerpos nacidos en el mismo punto se apartan solos (si son cientos salen despedidos: mejor repartirlos un poco), y
uno que sale disparado sin control (dos atados de tamaños muy distintos, o uno dentro de otro) vuelve a donde estaba, quieto, y se avisa.
Se pueden tocar 65 536 parejas a la vez: si hay más, algunas se atraviesan, y también se avisa.

### En pantallas de más de 60 Hz
La física da siempre 60 pasos por segundo, y muchas pantallas enseñan 75, 120 o 144 imágenes. Para que lo que mueve no se quede quieto en
una y salte en la siguiente, entre dos pasos cada cosa se ve de camino entre donde estaba y donde está. Vale para los cuerpos, los
personajes y cualquier nodo que un script mueva en `_physics_process`, en 2D y en 3D. No hay que hacer nada:

- En **`_process`** las cosas están **donde se ven**: una cámara, una etiqueta o un `look_at` que siguen a alguien desde ahí van a la par.
- En **`_physics_process`** están **donde las tiene la física**. El juego sale igual en cualquier pantalla.
- Si un script pone algo en otro sitio, está ahí desde ese momento y no se ve por el camino. Lo que `_process` va moviendo por su cuenta
  (una coordenada, el giro) se queda como lo deja.
- Con 60 imágenes por segundo cada una lleva su paso y no hay nada que hacer.

A cambio, lo que mueve la física se ve como mucho un paso más tarde (16 ms; a 120 Hz, la mitad). Si un juego no lo quiere:
`smooth_motion = false` en `project.nuvia`, o *Movimiento suave* en los ajustes del proyecto.

Cualquier número vale: lo que se pasa de lo que se puede calcular (5 millones de píxeles, un millón por segundo) se recorta.

## Si vienes de Godot (o de una versión anterior de Nuvia)

| Antes | Ahora |
|---|---|
| `StaticBody2D` / `RigidBody2D` + `CollisionShape2D` | `Shape2D` (o `ColorRect`, `Sprite2D`) con `body` |
| `CharacterBody2D` + forma | `Walker2D`; la posición son los pies |
| `velocity.y += gravedad * delta` y `move_and_slide()` | nada: lo hace el motor |
| `velocity.y = -520` para saltar | `jump(520)` |
| `is_on_floor()`, `is_on_wall()`, `is_on_ceiling()` | `on_floor`, `on_wall`, `on_ceiling` |
| `rotation` en radianes, `rotation_degrees` | `rotation`, en grados |
| `Area2D` + forma | `Zone2D` |
| `get_overlapping_bodies()`, `overlaps_body(x)` | `overlapping()`, `x in zona.overlapping()` |

Si una escena usa un nombre antiguo, el error dice cuál probar.

## Estado
- Verificado en **Windows**, con la y hacia abajo y hacia arriba: caer, caminar, saltar, rampas, pared, empujar cajas, plataformas, zonas,
  polígonos dinámicos, capas, juntas. Pruebas: `tests/physics2d_test.odin`, `touch_test.odin` (contactos y cambios en marcha) y
  `solids3d_test.odin` (el mismo examen para el personaje 2D y el 3D, y números disparatados).
- **Linux / macOS**: el CI de plantillas ejecuta `tests/ci/physics_smoke` (caja y cuerda). Lo demás, sin probar.
- **Android**: compila y enlaza; las formas, el Walker2D y las juntas rompibles, sin probar en dispositivo.
- Las librerías de Box2D: Windows y macOS vienen con Odin; Linux y Android se compilan una vez (`tools/box2d/README.md`).
- Falta: subir escalones altos (el `Walker3D` sí los sube), romper juntas por torque.
