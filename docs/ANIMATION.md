# Animación

Animaciones de modelos 3D: ver [3D.md](3D.md#animaciones-de-modelos).

## AnimatedSprite2D

Hoja de sprites (`hframes` x `vframes` celdas, por filas) con animaciones por rangos de fotogramas.

```
[AnimatedSprite2D] Hero
    texture = "sheet.png"
    hframes = 4
    fps = 8.0
    animations = "idle:0-1,run:2-3"     # nombre:desde-hasta (o "salto:5" para un solo fotograma)
    animation = "idle"                  # empieza a reproducirse al cargar la escena
```

| Propiedad | Descripción |
|---|---|
| `texture`, `hframes`, `vframes` | Hoja y rejilla. El tamaño de una celda es `textura / (hframes, vframes)` (o `size` si se fija). |
| `frame` | Fotograma actual (se puede fijar a mano; no anima). |
| `fps` | Fotogramas por segundo (10 por defecto). |
| `loop` | `true` por defecto; con `false` se detiene en el último fotograma. |
| `animations` / `animation` | Rangos con nombre / animación actual (asignar `animation` la arranca). |
| `playing` | Si avanza. |
| `centered`, `modulate`, `scale`... | Como `Sprite2D`. |

Métodos: `play(nombre)` (sin argumento continúa la actual), `stop()`.
Señal: `animation_finished` (sólo con `loop = false`).

El orden de las propiedades en `.nscn` importa: `texture/hframes` → `animations` → `animation` (el editor ya los guarda así).

En el editor se ve el fotograma indicado por `Frame`; las animaciones sólo corren al ejecutar el juego. Inspector: textura, H/V frames, Frame, FPS y el texto `Anims` (Enter para aplicar).

## Tweens

```
var tw = Game.tween(nodo, "position", Vec2(200, 100), 1.0, "in_out")
tw.finished.connect(self.on_done)
tw.kill()                 # cancelar
```

`Game.tween(nodo, propiedad, destino, segundos, ease = "linear")` anima desde el valor actual. Eases: `linear`, `in`, `out`, `in_out` (cuadráticos). Un tween nuevo sobre la misma propiedad del mismo nodo sustituye al anterior. `tw.running` indica si sigue activo.

Límites: sólo propiedades `float` y `Vec2` (`position`, `scale`, `rotation`, `zoom`, `size`...); no enteros (`z_index`, `frame`) ni colores. Los tweens avanzan en `_process` (tiempo real), no en física.

## Estado

Verificado en Windows con `examples/animation`: ciclo de fotogramas, `animation_finished`, tween con `finished`, recorte de UV (captura). Guardado de escena y panel del editor: sólo compilados (sin probar a mano).

Para secuencias, paralelismo, bucles y yoyo usa **Flux** (`FLUX.md`).
