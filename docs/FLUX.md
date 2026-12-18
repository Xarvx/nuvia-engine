# Flux — líneas de tiempo de animación

`Flux` es el sistema de tweens de Nuvia. En vez de lanzar tweens sueltos, se construye una **línea de tiempo** encadenable formada por **etapas** que se ejecutan una detrás de otra; dentro de una etapa los pasos corren **en paralelo**.

```
Flux.new() \
    .go(caja, "position", Vec2(300, 100), 0.6) \
    .go(caja, "color", [1.0, 0.4, 0.4, 1.0], 0.6) \
    .then() \
    .wait(0.2) \
    .go(caja, "scale", Vec2(2, 2), 0.3).ease("out_back")
```

Cada método devuelve el propio Flux, así que se puede encadenar (con `\` para continuar la línea) o llamar por separado:

```
var f = Flux.new()
f.go(caja, "position", Vec2(300, 100), 0.6)
f.then()
f.call(self.on_arrived)
f.finished.connect(self.on_done)
```

## Crear

`Flux.new(autostart = true)`. Con `autostart = false` hay que llamar a `play()`.

## Pasos

| Método | Efecto |
|---|---|
| `go(nodo, "propiedad", destino, segundos)` | Anima una propiedad `float`, `Vec2` o color (`[r, g, b, a]`) desde su valor al empezar el paso. |
| `then()` | Cierra la etapa: lo siguiente empieza cuando termine todo lo anterior. |
| `wait(s)` | Etapa de espera. |
| `call(callable)` | Ejecuta un `Callable` al llegar a esa etapa. |

## Modificadores (afectan al último paso añadido)

`ease("nombre")`, `delay(s)`.

## Modificadores de la línea de tiempo

| Método | Efecto |
|---|---|
| `loop(n = 0)` | Repite `n` veces (`0` = infinito). |
| `yoyo()` | Cada repetición va hacia atrás. |
| `speed(x)` | Multiplicador de velocidad. |
| `play()` / `pause()` / `restart()` / `kill()` | Control. |

Propiedades: `running`, `paused`, `done`. Señal: `finished`.

## Curvas (`ease`)

`linear`, `in`, `out`, `in_out` (cuadrática) y `<in|out|in_out>_<quad|sine|cubic|quart|expo|back|bounce|elastic>`.

## Notas

- Si un nodo se libera (`queue_free`) mientras se anima, el paso se descarta sin error.
- Los valores de partida se capturan cuando el paso empieza, así una etapa parte de donde dejó la anterior.
- Los Flux los recoge el GC cuando terminan y nadie los referencia; ver `GC.md`.
- `Game.tween(...)` sigue existiendo para casos de un solo paso y comparte las mismas curvas.

Ejemplo ejecutable con autocomprobación: `examples/flux`.
