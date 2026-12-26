# Audio

Mezclador software sobre el audio de SDL2 (`engine/audio.odin`); sin dependencias extra. Formatos: **WAV** (8/16/32 bits, entero o float, mono/estéreo, cualquier frecuencia) y **OGG Vorbis**. Todo se decodifica una vez a 44,1 kHz estéreo y se cachea por ruta. Hasta 32 voces simultáneas.

## API KScript (`Audio`)

```
var id = Audio.play("jump.wav", 0.6)        # efecto; volumen opcional (1.0). Devuelve un id (-1 si no hay audio)
Audio.play_music("theme.ogg", 0.8, true)    # música (volumen, loop); sustituye a la anterior
Audio.stop(id)
Audio.stop_music()
Audio.stop_all()
Audio.is_playing(id)                        # bool
Audio.volume = 0.5                          # volumen maestro (0..2); también se puede leer
Audio.available                             # false si no hay dispositivo de audio
```

- Una ruta que no existe o no se puede decodificar es un error de runtime (se loguea; el juego sigue).
- Sin dispositivo de audio el motor sigue funcionando en silencio (`play` devuelve -1).
- El editor no abre audio; sólo suena al ejecutar (Play / `nuvia run` / exportado).

## Estado

Verificado en Windows: carga de WAV, reproducción, fin de la voz, error por archivo inexistente, export. **No se ha podido comprobar auditivamente** (sólo estado de las voces). OGG: se carga y se reproduce en juegos exportados de Windows y Linux (antes de 2026-12-26 cargar cualquier sonido en un juego exportado lo cerraba). Android: los sonidos cargan sin errores en un Galaxy S25 Ultra. Linux (Ubuntu en WSL2, PulseAudio): un WAV y un OGG de un juego exportado, grabados a la salida del sistema, son iguales a los originales y al volumen pedido (2026-12-26).

Límites: sin paneo/pitch/buses, sin streaming (los archivos se decodifican enteros: evitar músicas muy largas en WAV).
