# Partículas

Fuego, humo, lluvia, chispas, polvo, una explosión: muchos dibujos pequeños que salen de un sitio y duran un momento. `Particles2D` y
`Particles3D` son lo mismo, uno en píxeles y otro en metros. Ejemplos: `examples/particles` y `examples/particles3d`.

```
[Particles2D] Fire
    position = Vec2(300, 492)
    rate = 70                                    # cuántas salen cada segundo
    life = Vec2(0.5, 1.1)                        # segundos que dura cada una
    spread = 14
    speed = Vec2(70, 150)
    size = Vec2(30, 54)
    grow = 0                                     # al final no queda nada
    colors = ["#ffb040", "#ff6a20", "#c0200000"] # por los que pasa
    glow = 1                                     # es luz
```

**Donde caben dos números, son un mínimo y un máximo**, y a cada partícula le toca algo entre los dos: `life = Vec2(0.5, 1.1)`. Un solo número,
`life = 1`, es el mismo para todas.

## Cómo salen

| | |
|---|---|
| `playing` | Si siguen saliendo. Al ponerlo en `false`, las que ya están fuera duran hasta su final |
| `rate` | Cuántas cada segundo |
| `life` | Segundos que dura cada una (uno o dos números) |
| `direction` | Hacia dónde, en los ejes del nodo: si el nodo gira, van hacia otro lado. Con ceros, a todas partes |
| `spread` | Los grados que se abre el abanico, o el cono en 3D: 0 = todas igual, 360 = a todas partes |
| `speed` | Píxeles o metros por segundo (uno o dos números) |
| `gravity` | Lo que cae más deprisa cada segundo. Con menos de 0, sube |
| `drag` | Cuánto la frena el aire: con 1 pierde dos tercios de su velocidad cada segundo |
| `area` | El tamaño de la caja, con el nodo en medio, donde nacen: `Vec2(1100, 0)` para una nevada. Con ceros, todas en el mismo punto |
| `follow` | Si las que ya están fuera se mueven con el nodo. Sin él se quedan en el mundo, y lo que se mueve deja un rastro |
| `head_start` | Segundos que ya lleva en marcha al empezar: una lluvia que ya cae por todas partes, una chimenea con su humo |

## Cómo son

| | |
|---|---|
| `texture` | Su dibujo. Con `hframes` y `vframes` es una hoja, y cada una pasa por todos sus dibujos a lo largo de su vida |
| `shape` | Lo que son sin dibujo: `"soft"` (una mancha suave), `"circle"` o `"box"` |
| `size` | Lo que mide cada una al nacer, en píxeles o metros (uno o dos números) |
| `grow` | Cuántas veces su tamaño mide al final: 0 = se encoge hasta desaparecer, 1 = igual, 4 = crece como el humo |
| `angle`, `spin` | Cómo está girada al nacer y cuántos grados gira cada segundo (uno o dos números) |
| `trail` | Si no es 0, cada una es tan larga como lo que avanza en esos segundos: chispas, lluvia, estrellas |
| `colors` | Los colores por los que pasa, hasta 8. Si el último no se ve (`#ff000000`), se va apagando |
| `color` | Un tinte para todas a la vez, también para las que ya están fuera |
| `glow` | Cuánto de ella es luz, que se suma a lo que hay detrás en vez de taparlo: 0 el humo, 1 el fuego |

## Desde un script

```
$Fire.play()                                     # o playing = true
$Fire.stop()                                     # no salen más, y cuando se va la última emite `finished`
$Hits.burst(12, enemy.global_position, "#ff5040") # doce de golpe, ahí y de ese color
$Trail.clear()                                   # fuera todas, por ejemplo después de llevar el nodo lejos
print($Fire.count)                               # cuántas hay
```

- `burst(count, at = null, color = null)` las suelta de golpe, esté o no en marcha. **Un solo nodo con `playing = false` sirve para todos los golpes
  de un juego**: no hace falta crear uno por explosión, y se dibujan todas de una vez.
- `finished` se emite cuando ya no va a salir ninguna y se acaba de ir la última. Para una explosión que se borra sola:

  ```
  var boom = BOOM.instance()
  add_child(boom)
  boom.finished.connect(boom.queue_free)
  boom.burst(40)
  ```

## Lo que conviene saber

- **Son solo dibujo.** No chocan con nada, no son nodos y no salen en `get_children`.
- **Se ven igual en un equipo lento que en uno rápido**: dónde está cada una se calcula exacto, dure lo que dure cada imagen.
- Con el juego en pausa se paran, salvo con `while_paused`.
- Un nodo tiene hasta 10 000 a la vez; las que no caben no salen. Salen `rate * life`, así que 500 por segundo que duran 3 son 1500.
- En 3D miran siempre a la cámara, lo que está delante las tapa y no tienen sombra. Solo se ordenan de lejos a cerca las que tapan algo (`glow` menor que 1).
- Lo que cuesta es sobre todo lo que ocupan en la pantalla: mil chispas son gratis, y veinte nubes de humo tan grandes como la pantalla no. Al llegar a 400 veces la pantalla entera (40 en 2D sin tarjeta gráfica) las que faltan no se ven, y se avisa.

## En el editor

Las del nodo elegido, y las de lo que tiene dentro, se mueven como en el juego. Las demás se quedan como estarían después de un rato. *Probar una
ráfaga*, en el inspector, suelta unas cuantas para ver las que solo salen con `burst`. En la vista, en verde, la caja donde nacen y hacia dónde van.

## Cuánto cuesta

Milisegundos por imagen de todo el juego, con 10 000 partículas moviéndose, en una ventana de 960×540 (Core i7-7700HQ con Intel HD 630, `-Release`):

| | |
|---|---|
| 2D, puntos redondos | 1,1 |
| 2D, luz que gira y cambia de color | 1,3 |
| 2D, 60 manchas de humo de 300 px | 0,8 |
| 3D, puntos redondos | 3,0 por software, 1,9 con `gl` |
| 3D, luz | 2,4 por software, 1,6 con `gl` |

## Cómo está hecho

`engine/particles.odin` las mueve y las dibuja en 2D; `engine/particles3d.odin` las prepara para los dos dibujantes de 3D ([RENDER.md](RENDER.md)), que
dejan lo mismo: `lo que había * (1 - lo que tapa) + su color`. Lo que tiene cada nodo es un `Spray` (sus ajustes) y un `Cloud` (las que están fuera). Pruebas:
`tests/particles_test.odin`, `tests/draw_test.odin` y `tests/editor/particles.hand`.
