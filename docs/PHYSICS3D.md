# Física 3D

Sobre [Jolt Physics](https://github.com/jrouwe/JoltPhysics). En Nuvia **no hay nodos "cuerpo" y "forma" separados**: un
`Mesh3D` con `body` distinto de `"none"` *es* el cuerpo, y su forma de colisión sale de su propio `shape` y `size`, o de su `model`:
triángulo a triángulo si es `"static"` o `"kinematic"`, y como su contorno sin huecos si es `"dynamic"`.
Ejemplo: `examples/physics3d`. La [física 2D](PHYSICS.md) usa el mismo modelo y los mismos nombres (`Shape2D`, `Walker2D`, `Zone2D`, `Joint2D`).

## Mesh3D como cuerpo

| Propiedad | Qué hace |
|---|---|
| `body` | `"none"` (por defecto), `"static"` (suelo, paredes), `"dynamic"` (lo mueve la física), `"kinematic"` (lo mueves tú y empuja a los demás). |
| `mass` | Masa en kg (1). |
| `friction` | Rozamiento (0.5). |
| `bounce` | Rebote 0..1 (0). |
| `gravity_scale` | Multiplica la gravedad (1). |
| `velocity` | Velocidad lineal (Vec3), se lee y se escribe. |
| `spin` | Giro en grados por segundo alrededor de cada eje del mundo (Vec3), se lee y se escribe. |
| `lock_rotation` | `true`: nunca gira (solo se desplaza). |
| `layer`, `mask` | En qué capas está y con cuáles choca (ver [Capas](#capas)). |

`push(impulso)` da un empujón instantáneo. `velocity`, `spin` y `push` valen desde el mismo momento en que creas el cuerpo, y todo se puede
cambiar en marcha (`size`, `shape`, `mass`, `body`...): sigue con la velocidad que llevaba.

Moverlos desde un script, tenerlos dentro de otros nodos y las señales funcionan [igual que en 2D](PHYSICS.md#shape2d-y-los-demás-cuerpos):
un `"dynamic"` se teletransporta y vive en el mundo; un `"static"` o `"kinematic"` va con lo que lo contiene, y el `"kinematic"` empuja lo que
encuentra por el camino (salvo de un salto: más de 40 unidades por segundo o 43 grados de golpe).

```
var caja = Mesh3D.new()
caja.body = "dynamic"
caja.bounce = 0.4
add_child(caja)
caja.push(Vec3(0, 6, 0))
```

Formas: `box`, `sphere`, `cylinder`, `cone` y `plane` (una losa gruesa bajo la superficie, para que nada la atraviese), sólidas donde se
ven: también estiradas, reflejadas o inclinadas por la escala de lo que las contiene. Las que dejan de ser redondas (un huevo, un cono
aplastado) se hacen con caras planas, a un 1–5 % de la forma perfecta. Lo que va deprisa no atraviesa paredes finas.

## Walker3D: el personaje
Una cápsula con el origen **en los pies**, siempre de pie. Tú pones `velocity` (x, z = hacia dónde caminas); la gravedad y el suelo los lleva
el motor. Sube escalones (hasta 0.4, o un cuarto de su altura), se pega a las rampas y a los escalones que bajan, y se frena en pendientes
demasiado empinadas.

| Propiedad / método | |
|---|---|
| `velocity` | Vec3. Pon x y z cada frame; `y` la gestiona el motor mientras estás en el aire. |
| `on_floor`, `on_wall`, `on_ceiling` | `true` si pisa suelo, toca una pared o da con la cabeza (solo lectura). |
| `jump(velocidad)` | Salta si está en el suelo; devuelve si saltó. |
| `radius`, `height` | Tamaño de la cápsula (0.35, 1.8). |
| `gravity` | Aceleración hacia abajo (22). **`0` = se mueve libre en todas direcciones** (nadar, volar). |
| `max_slope` | Pendiente máxima en grados (50). |
| `mask` | Capas con las que choca. En un Walker3D manda solo su propia máscara. |

Un Walker3D **empuja** los cuerpos dinámicos contra los que camina, en cualquier dirección (fuerza limitada), y **no pesa** sobre lo que pisa (a propósito: con masa, Jolt le suma su peso como impulso a lo que pisa y una caja ligera sale disparada o tiembla). Los cuerpos dinámicos llevan un pequeño amortiguamiento, así que una bola empujada termina parando.
Los cuerpos sueltos tampoco lo mueven a él: lo que le cae encima o le lanzan rebota. Una pared `"kinematic"` que avanza sí lo aparta.
Lo que tiene bajo los pies **lo lleva encima**, se mueva o gire: una plataforma `"kinematic"`, también si sube o baja deprisa, o un cuerpo suelto
como un ascensor con motor. Si salta conserva la velocidad de la plataforma (`examples/sparks`, `raft.ks`).
Tampoco tiene malla: ponle un `Mesh3D` hijo para dibujarlo.

```
func _physics_process(delta):
    var dir = Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
    hero.velocity = Vec3(dir.x * 5, hero.velocity.y, dir.y * 5)
    if Input.is_action_just_pressed("ui_accept"):
        hero.jump(8)
```

## Señales de contacto: `touched`
Un `Mesh3D` con `body` y un `Walker3D` emiten `touched(otro)` cuando empieza a tocar a otro cuerpo y `untouched(otro)` cuando deja de tocarlo.

```
crate.touched.connect(self.on_touch)
func on_touch(other):
    print("toqué a ", other.name)
```
Cuando un Walker3D toca a un cuerpo se enteran los dos. Cada `touched` tiene su `untouched`, también si uno de los dos se va del juego;
solo al cambiar de escena no se avisa de nada.

## Capas
Las mismas que en 2D: 32 capas, con nombre si quieres (`layers` en `project.nuvia`; ver [PHYSICS.md](PHYSICS.md)). `layer` dice en
cuáles está el nodo y `mask` con cuáles choca. Dos cuerpos chocan si la máscara de **cada uno** incluye una capa del otro. Una
`Zone3D` ve lo que esté en su `mask`, y `raycast` acepta una máscara como tercer argumento.

## Juntas (Joint3D)
`Joint3D` ata dos `Mesh3D` con cuerpo, o uno a un `Walker3D`. Tiene las mismas propiedades que `Joint2D` y [se cambia en marcha igual](PHYSICS.md#juntas-joint2d);
su **posición y rotación** son el ancla, leídas al atarlos. `a` es el cuerpo que se mueve y `b` de qué cuelga (vacío = el mundo). Ejemplo: `examples/joints3d`.

| `type` | Qué hace |
|---|---|
| `pin` | Bisagra alrededor del **eje y** de la junta: una puerta funciona tal cual. Gira la junta para otras bisagras. `limit` en grados (de -180 a 180). |
| `ball` | Rótula: gira libre en todas direcciones (cadenas, lámparas). Solo en 3D. |
| `spring` | Muelle entre los centros. `length`, `hertz`, `damping`. |
| `rope` | Cuerda: se pueden acercar, pero no alejarse más de `length`. |
| `slider` | `a` se desliza por el **eje x** de la junta sin girar (ascensores). `limit` en unidades. |
| `weld` | Los pega. |

- `motor_speed` mueve un `pin` (grados por segundo) o un `slider` (unidades por segundo); `motor_force` es su fuerza máxima
  (0 = cien veces lo que cuesta levantar los dos cuerpos). Frena para parar justo en su `limit`.
- Con `hertz` mayor que 0 y sin motor, `pin` y `slider` vuelven solos a donde empezaron (puerta con muelle).
- `limit` tiene que incluir la posición inicial (el 0): si no, el motor lo ajusta para que la incluya.
- `break_force` (newtons): si tira más, se rompe, emite `snapped` y `broken` pasa a `true`. Ponlo a `false` para repararla.
- Solo lectura: `active`, `angle`, `offset`, `stretch`, `force`.
- `wheel` solo existe en 2D: en 3D una rueda es un `pin` con motor.

```
var j = Joint3D.new()
j.type = "pin"
j.position = Vec3(-0.5, 1, 0)
j.a = "../Puerta"
j.limit = Vec2(-90, 90)
add_child(j)
```

## Zone3D: zonas
Un volumen invisible (`shape`, los mismos que un `Mesh3D`, y `size`) que sabe qué hay dentro. Señales `body_entered(cuerpo)` y
`body_exited(cuerpo)`, y `overlapping()` que devuelve la lista de lo que está dentro ahora. Ve cuerpos `"dynamic"` y
`"kinematic"` y Walker3D cuya capa esté en su `mask`. El test es exacto con las formas (un modelo cuenta como su caja), funciona igual con o sin
Jolt, y lo que solo comparte borde está fuera. Se mueve, rota y escala como cualquier nodo 3D.

```
get_node("Meta").body_entered.connect(self.llego)
func llego(quien):
    if quien == hero: print("¡ganaste!")
```
Ejemplo: la plataforma dorada de `examples/physics3d`.

## Physics3D (global)
- `Physics3D.gravity` (Vec3, por defecto `(0, -9.81, 0)`), se lee y se escribe.
- `Physics3D.raycast(desde, hasta, mascara)` -> `null` o `{position, normal, distance, node}`. La máscara es opcional.
- `Physics3D.near(donde, radio, mascara)` -> los cuerpos que tienen algo de ellos a esa distancia o menos, el más cercano primero, como en 2D
  (docs/PHYSICS.md). Un modelo cuenta como la caja que lo rodea.
- `Physics3D.available` -> `false` si este binario se compiló sin Jolt. Un juego con cuerpos 3D lo dice entonces en un aviso.

## Cómo funciona
[Como la 2D](PHYSICS.md#cómo-funciona), con Jolt en lugar de Box2D (`engine/physics3d.odin`, `shapes3d.odin`, `walker3d.odin`, `joint3d.odin`): hasta
65536 cuerpos y 32768 contactos a la vez. En pantallas de más de 60 Hz también [se ve lo que hay entre dos pasos](PHYSICS.md#en-pantallas-de-más-de-60-hz).
La malla de triángulos de un modelo se prepara una vez y la comparten todos los que lo usan.
Jolt reparte su trabajo entre el hilo del juego y otro del motor. Un cuerpo que sale disparado sin control vuelve a donde estaba, y se avisa.

## Estado
- Verificado en **Windows** (caída, apilado, rebote, rayos, caminar, saltar, aterrizar, plataformas, capas, juntas, formas estiradas, objetos
  rápidos; `tests/physics3d_test.odin`, `solids3d_test.odin`, `touch_test.odin`).
- **Android**: verificado en un Galaxy S25 Ultra con `examples/joints3d` (bisagra, cadena que se rompe, ascensor, ventilador, muelle, `Walker3D` con controles táctiles, 60 fps). Gama media y baja, sin probar.
- **Linux (x86-64) / macOS (arm64) / Windows**: el CI de plantillas compila Jolt (`tools/jolt/build_posix.sh`, `build_windows_ci.ps1`) y ejecuta `tests/ci/physics_smoke` (una caja 3D con Jolt y una 2D con Box2D deben caer y quedar en reposo, y una cuerda 2D y otra 3D aguantar): **verificado en los runners de CI** (cabeceras sin pantalla, SDL "dummy"), no en un equipo real de Linux/macOS. Sin Jolt `Physics3D.available` es `false` y los cuerpos no se mueven.
- Cómo obtener las librerías: `tools/jolt/README.md`.
