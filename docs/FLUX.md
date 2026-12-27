# Flux — líneas de tiempo de animación

Un `Flux` hace que las cosas cambien poco a poco. Es una **línea de tiempo** encadenable formada por **etapas** que se ejecutan una detrás de otra; dentro de una etapa los pasos corren **en paralelo**.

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
| `go(nodo, "propiedad", destino, segundos)` | Lleva algo desde el valor que tenga al empezar el paso hasta `destino`: una propiedad que sea un número con decimales, un `Vec2`, un `Vec3` o un color (`"#ff8800"` o `[r, g, b, a]`), una **variable del script** de ese nodo, o una forma de la cara de un modelo (`"morph.smile"`). |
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
| `speed(x)` | Velocidad: `2` va al doble. |
| `play()` / `pause()` / `restart()` / `kill()` | Control. |

Propiedades: `running`, `paused`, `done`. Señal: `finished`.

## Curvas (`ease`)

`linear`, `in`, `out`, `in_out` (cuadrática) y `<in|out|in_out>_<quad|sine|cubic|quart|expo|back|bounce|elastic>`.

## Notas

- Si un nodo se libera (`queue_free`) mientras se anima, el paso se descarta sin error.
- Lo que no puede animarse (una propiedad que no existe, un destino de otro tipo) da un error con la línea al llamar a `go`, no más tarde.
- Si dos pasos mueven lo mismo a la vez, manda el último. Una función llamada con `call` puede añadir pasos, parar o reiniciar el propio Flux.
- Con `Game.paused = true` se detienen, salvo los que mueven nodos con `while_paused`.
- Los valores de partida se capturan cuando el paso empieza, así una etapa parte de donde dejó la anterior.
- Los Flux los recoge el GC cuando terminan y nadie los referencia; ver `GC.md`.
- `Game.tween(nodo, "propiedad", destino, segundos, curva)` es la forma corta para un solo paso: da un Flux ya en marcha. Otro `Game.tween` sobre lo mismo sustituye al anterior.

Ejemplo ejecutable con autocomprobación: `examples/flux`.
