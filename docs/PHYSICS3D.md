# Física 3D

Sobre [Jolt Physics](https://github.com/jrouwe/JoltPhysics). En Nuvia **no hay nodos "cuerpo" y "forma" separados**: un
`Mesh3D` con `body` distinto de `"none"` *es* el cuerpo, y su forma de colisión sale de su propio `shape` y `size`.
Ejemplo: `examples/physics3d`. La [física 2D](PHYSICS.md) usa el mismo modelo y los mismos nombres (`Shape2D`, `Walker2D`, `Zone2D`).

## Mesh3D como cuerpo

| Propiedad | Qué hace |
|---|---|
| `body` | `"none"` (por defecto), `"static"` (suelo, paredes), `"dynamic"` (lo mueve la física), `"kinematic"` (lo mueves tú y empuja a los demás). |
| `mass` | Masa en kg (1). |
| `friction` | Rozamiento (0.5). |
| `bounce` | Rebote 0..1 (0). |
| `gravity_scale` | Multiplica la gravedad (1). |
| `velocity` | Velocidad lineal (Vec3), se lee y se escribe. |

`push(impulso)` da un empujón instantáneo. Mover un cuerpo dinámico con `position = ...` lo **teletransporta** (y le quita la
velocidad). Un `"static"` o `"kinematic"` que se mueve desde script se recoloca solo.

```
var caja = Mesh3D.new()
caja.body = "dynamic"
caja.bounce = 0.4
add_child(caja)
caja.push(Vec3(0, 6, 0))
```

Formas: `box`, `sphere`, `cylinder` y `plane` (una losa gruesa bajo la superficie, para que nada la atraviese) se ajustan a
`size * scale`; `cone` usa un cilindro (aproximación). La rotación del padre se respeta, pero conviene que los padres de un
cuerpo sean `Node` o `Node3D` sin escala.

## Walker3D: el personaje
Una cápsula con el origen **en los pies**. Tú pones `velocity` (x, z = hacia dónde caminas); la gravedad y el suelo los lleva
el motor. Sube escalones pequeños, se pega a rampas y se frena en pendientes demasiado empinadas.

| Propiedad / método | |
|---|---|
| `velocity` | Vec3. Pon x y z cada frame; `y` la gestiona el motor mientras estás en el aire. |
| `on_floor` | `true` si pisa suelo (solo lectura). |
| `jump(velocidad)` | Salta si está en el suelo; devuelve si saltó. |
| `radius`, `height` | Tamaño de la cápsula (0.35, 1.8). |
| `gravity` | Aceleración hacia abajo (22). |
| `max_slope` | Pendiente máxima en grados (50). |

Un Walker3D **empuja** los cuerpos dinámicos contra los que camina, en cualquier dirección (fuerza limitada), y **no pesa** sobre lo que pisa (a propósito: con masa, Jolt le suma su peso como impulso a lo que pisa y una caja ligera sale disparada o tiembla). Los cuerpos dinámicos llevan un pequeño amortiguamiento, así que una bola empujada termina parando.
Tampoco tiene malla: ponle un `Mesh3D` hijo para dibujarlo.

```
func _physics_process(delta):
    var dir = Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
    hero.velocity = Vec3(dir.x * 5, hero.velocity.y, dir.y * 5)
    if Input.is_action_just_pressed("ui_accept"):
        hero.jump(8)
```

## Señales de contacto: `touched`
Un `Mesh3D` con `body` emite `touched(otro)` cuando empieza a tocar a otro cuerpo y `untouched(otro)` cuando deja de tocarlo.

```
crate.touched.connect(self.on_touch)
func on_touch(other):
    print("toqué a ", other.name)
```
(Los Walker3D todavía no emiten `touched`; usa una `Zone3D`.)

## Zone3D: zonas
Un volumen invisible (`shape`: `box`, `sphere` o `cylinder`, y `size`) que sabe qué hay dentro. Señales `body_entered(cuerpo)` y
`body_exited(cuerpo)`, y `overlapping()` que devuelve la lista de lo que está dentro ahora. Ve cuerpos `"dynamic"` y
`"kinematic"` y Walker3D. El test es aproximado a propósito: un cuerpo cuenta como dentro cuando su esfera envolvente toca la
zona (así funciona igual con o sin Jolt y casi no cuesta). Se mueve y rota como cualquier nodo 3D.

```
get_node("Meta").body_entered.connect(self.llego)
func llego(quien):
    if quien == hero: print("¡ganaste!")
```
Ejemplo: la plataforma dorada de `examples/physics3d`.

## Physics3D (global)
- `Physics3D.gravity` (Vec3, por defecto `(0, -9.81, 0)`), se lee y se escribe.
- `Physics3D.raycast(desde, hasta)` -> `null` o `{position, distance, node}`.
- `Physics3D.available` -> `false` si este binario se compiló sin Jolt.

## Cómo funciona
Cada paso fijo (60 Hz, tras `_physics_process`): se crean/recrean los cuerpos nuevos o cuyo tamaño/forma/masa cambió, se
sincronizan los movidos por scripts, se avanza Jolt y se copian las poses de los dinámicos a los nodos. Los nodos liberados
sueltan su cuerpo en el siguiente paso. En el editor la física no corre (solo al ejecutar).

## Estado
- Verificado en **Windows** (caída, apilado, rebote, rayos, caminar, saltar, aterrizar).
- **Android**: la plantilla compila y enlaza con Jolt (arm64); sin probar en dispositivo.
- **Linux (x86-64) / macOS (arm64) / Windows**: el CI de plantillas compila Jolt (`tools/jolt/build_posix.sh`, `build_windows_ci.ps1`) y ejecuta `tests/ci/physics_smoke` (una caja 3D con Jolt y una 2D con Box2D deben caer y quedar en reposo): **verificado en los runners de CI** (cabeceras sin pantalla, SDL "dummy"), no en un equipo real de Linux/macOS. Sin Jolt `Physics3D.available` es `false` y los cuerpos no se mueven.
- Falta: `touched` en Walker3D, juntas, formas de malla, capas.
- Cómo obtener las librerías: `tools/jolt/README.md`.
