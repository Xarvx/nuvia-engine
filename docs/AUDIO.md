# Sonido

Un mezclador propio sobre el audio de SDL2 (`engine/audio.odin`), sin más dependencias. Lee **.wav** (8, 16, 24 o 32 bits, mono o estéreo) y
**.ogg** (Vorbis), a cualquier frecuencia; otro formato (mp3, flac, opus) se avisa diciendo cuál es.

```
Audio.play("jump.wav")                       # un efecto
Audio.play("coin.wav", 0.6, 1.2)             # más bajo y más agudo
Audio.play_at("bark.wav", $Dog)              # suena donde está el perro, y lo sigue
Audio.play_music("theme.ogg", 0.8)           # la música: hay una a la vez, y se repite
Audio.play_music("boss.ogg", 0.8, true, 2)   # entra en dos segundos mientras la otra se va
```

| | |
|---|---|
| `Audio.play(archivo, volumen = 1.0, tono = 1.0, repetir = false)` | Un efecto. Da su **número**. `tono` 2 = una octava más agudo y el doble de rápido. |
| `Audio.play_at(archivo, sitio, volumen = 1.0, tono = 1.0, repetir = false, alcance = 0)` | Lo mismo, desde un sitio: un `Vec2`, un `Vec3` o un **nodo**, al que sigue. |
| `Audio.play_music(archivo, volumen = 1.0, repetir = true, fundido = 0.0)` | La música, en lugar de la que hubiera. Si ya suena esa misma, sigue como iba. |
| `Audio.stop(número, segundos = 0.0)` · `Audio.stop_music(segundos = 0.0)` · `Audio.stop_all()` | Callan uno, la música o todo; con segundos, poco a poco. |
| `Audio.set_volume(número, volumen, segundos = 0.0)` · `Audio.set_pitch(número, tono)` | Cambian uno que está sonando: un motor que acelera, música que baja mientras alguien habla. |
| `Audio.is_playing(número)` | ¿Sigue sonando? |
| `Audio.volume`, `Audio.music_volume`, `Audio.sound_volume` | De 0 a 2: todo, solo la música, y todo lo demás. Lo que se guarda en un menú de opciones. |
| `Audio.available` | `false` si el equipo no tiene sonido. |

- **De dónde viene.** `play_at` se oye desde la cámara (`Camera2D`, o `Camera3D` para un `Vec3` y los nodos 3D): más bajo cuanto más lejos, y más por el lado en
  que está, sin callar nunca del todo el otro. A partir de `alcance` no se oye; con 0 es el doble del ancho que ve la cámara en 2D, y 40 en 3D. Si el nodo al que
  sigue desaparece, el sonido termina donde estaba, y uno que se repite se apaga.
- **Muchos a la vez.** Suenan hasta 32; uno más hace sitio callando al más antiguo que no se repita. Si entre todos pasan de lo que admite la tarjeta, baja el conjunto
  en vez de saturar.
- **Muchos iguales.** Si el mismo archivo se pide treinta veces en el mismo instante (treinta golpes de una explosión), suenan tres: más solo sería más fuerte.
  Los demás dan el número del último que sí suena.
- **Sin chasquidos.** Parar, cambiar de volumen o moverse de lado se hace siempre en unas milésimas, no de golpe.
- **Memoria.** Cada archivo se lee una vez, y las muestras se guardan como vienen. Un `.ogg` de más de 8 segundos no se descomprime entero: se hace mientras
  suena, así que una canción ocupa lo que su archivo y empieza al momento (un juego con una de 4 minutos: 44 MB de memoria en total, contra 122 descomprimiéndola). La
  música larga, en `.ogg`; los efectos cortos, en `.wav` u `.ogg`. Para que la primera vez que suenan no se lean en mitad de la partida: `Game.preload("sounds")`.
- **Lo que falta.** Un archivo que no está o no se entiende se avisa una vez, con la línea que lo pidió, y `play` da -1; mientras desarrollas se vuelve a buscar, y
  suena en cuanto aparece. De uno cortado o dañado se oye lo que esté bien.
- **Sin tarjeta de sonido** todo va igual, en silencio: los números valen y cada sonido dura lo suyo, así que un script que espere a que alguien termine de hablar no se
  queda esperando. Si se conectan unos auriculares a medio juego, lo que sonaba sigue por ellos.
- El editor no usa el sonido: solo suena al ejecutar (Play, `nuvia run` o exportado).

## Estado

Pruebas (`tests/audio_test.odin`): miran lo que saldría por la tarjeta (volumen, lado, tono, repetición sin huecos, fundidos, 32 sonidos a la vez, archivos dañados).
Linux (Ubuntu en WSL2, PulseAudio): un WAV y un OGG de un juego exportado, grabados a la salida del sistema, son iguales a los originales y al volumen pedido
(2026-12-26, antes de estos cambios). Android: los sonidos cargan sin errores en un Galaxy S25 Ultra. Enchufar y desenchufar auriculares: sin probar.

Todavía no hay: ecos ni otros efectos, ni un nodo de sonido que se coloque en el editor.
