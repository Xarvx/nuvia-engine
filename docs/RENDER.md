# Cómo dibuja Nuvia

Cada imagen se pinta de atrás hacia delante: el mundo 3D, los nodos 2D, lo que se queda fijo en la pantalla (`overlay` y los
controles) y la Konsole.
Para usarlo no hace falta saber nada de esto; aquí está lo que conviene conocer si un juego va lento o si vas a tocar el motor.

## 2D (`engine/draw2d.odin`)

Va siempre por la tarjeta gráfica, con `SDL_Renderer` (Direct3D, OpenGL, OpenGL ES o Metal, según la plataforma). Si no hay
aceleración, SDL lo hace con el procesador.

- **Un solo paseo por el árbol**: dónde está cada nodo, si se ve, y en qué orden va (`z_index`, y a igualdad el orden del árbol).
- **Lo que no se ve no cuesta**: ni nodos fuera de la pantalla ni casillas de un `TileMap` que no asoman.
- **Se envía por tandas**: todo lo seguido que usa la misma imagen va junto. Las letras de todas las fuentes y tamaños comparten
  láminas. Una tanda se corta al cambiar de imagen: si mil sprites alternan dos imágenes con el mismo `z_index`, ponlas en una hoja
  (`hframes`, `vframes`) o sepáralas con `z_index`.
- **Lo que no cambia no se repite**: las letras colocadas de un `Label` y los triángulos de un polígono se guardan hasta que cambian.

## 3D: dos renderizadores, una escena

```
árbol de nodos --> Render_Scene --> software  (engine/raster3d.odin)
                   cámara, luces,   gl        (engine/render_gl.odin)
                   cielo, mallas
```

Ninguno de los dos mira el árbol: reciben una descripción de lo que se ve (`engine/render_scene.odin`). Usan las mismas fórmulas, así
que se parecen: si se cambia una, hay que cambiarla en los dos.

Se elige en `project.nuvia` (o en Project settings): `renderer = "auto" | "gl" | "software"`. `auto` es `gl` en Android y `software` en el
resto. Si la GPU no sirve, se pasa solo al software y se avisa.

`render_scale` (0.25–1, 0.5 por defecto) es el tamaño de la imagen 3D respecto a la ventana, en los dos.

### Por software

Se ve igual en todas partes, no necesita drivers y funciona sin pantalla (pruebas, CI). En tres pasos:

1. Las esquinas de las mallas: dónde caen en la pantalla y cuánta luz del sol reciben. Las mallas que la cámara no ve se saltan.
2. Las filas de la imagen, en dos rondas: primero, qué triángulo se ve en cada píxel; después, el color de cada tramo de píxeles
   seguidos del mismo triángulo. Lo que queda detrás de otra cosa cuesta poco y no se colorea nunca. Los píxeles van de ocho en ocho.
3. Se suavizan los bordes (`antialias`).

Todo ello, y los mapas de sombras, se reparte entre los núcleos del procesador (`engine/parallel.odin`, hasta 8 hilos). El resultado no
depende de cuántos haya.

### Con la GPU

- `SDL_Renderer` se crea con su driver de OpenGL, así que el 2D no cambia y hay un contexto activo. Si no lo hay, o falta GL 3.0
  (GL ES 2 en Android), se usa el software.
- El 3D se dibuja en un framebuffer propio (MSAA x4 con `antialias`) que acaba en una textura de SDL y se enseña como cualquier otra.
  Nada vuelve al procesador. Lo que se toca del estado de GL se deja como estaba.
- Luz, niebla y bandas se calculan en las esquinas; sombras y lámparas, en cada píxel. Los mapas de sombras van en texturas RGBA8 con la
  altura repartida en los cuatro canales: vale también en OpenGL ES 2, que no asegura texturas de profundidad.
- GLSL 1.20 en escritorio y GLSL ES 1.00 en Android, con el mismo código.
- **Si la tarjeta lo olvida todo** (un móvil puede quitársela a un juego en segundo plano), se abre otra vez y se le vuelve a dar todo:
  imágenes, letras, mallas y sombreadores (`renderer_again`, `engine/window.odin`).

El editor dibuja siempre el 3D por software.

## El ritmo (`engine/clock.odin`)

- **`_process(delta)` recibe un tiempo parejo.** La pantalla enseña las imágenes a ritmo constante, pero el reloj se lee un poco antes
  o después; mover cosas con esas diferencias las hace temblar. Un fotograma que llega cuando se le espera dura lo que los demás, y lo que
  sobra o falta se devuelve poco a poco: el tiempo del juego nunca se separa del real.
- **`_physics_process` va a 60 pasos por segundo.** En una pantalla de 60 Hz cada imagen lleva un paso, sin imágenes con dos ni con
  ninguno. Si el juego se atasca, una imagen lleva 5 como mucho: va más lento en lugar de atascarse más.
- **A otros ritmos, lo que mueve la física se ve de camino entre dos pasos** (`engine/between.odin`; qué nota un script, en
  docs/PHYSICS.md). Después de los pasos, cada nodo que se movió en ellos se pone de verdad donde se va a ver: así `_process`, la cámara,
  el sonido y el dibujo están de acuerdo sin saber nada de esto. Al empezar la imagen siguiente vuelve a su sitio. Lo que se ve va por
  detrás del juego justo lo que hace falta para que siempre haya un paso ya dado: a 120 Hz, medio paso. A 60 no se hace nada.
- **`max_fps`** (0 = lo que dé la pantalla; 60 en Android) reparte las imágenes a distancias iguales, también cuando la pantalla va más
  deprisa. Sin `max_fps` y sin espera de la pantalla, el tope es 240.

La ventana de un juego más grande que la pantalla se encoge al abrirse, con la misma forma.

## Cuánto cuesta

Milisegundos por imagen de todo el juego (scripts, física y dibujo). Versión `-Release`, Core i7-7700HQ con Intel HD 630, ventana de 960×540:

| | |
|---|---|
| 5000 rectángulos girados, en tres `z_index` | 1,4 |
| los mismos, casi todos fuera de la pantalla | 0,5 |
| 400 textos | 2,4 |
| un mapa de 200×100 casillas que cambia, con 100 bolas | 0,8 |
| 1000 cajas que caen (2D) | 1,2 |
| 600 cajas que caen (3D, software) | 3,1 |

| Ejemplo | software | `gl` |
|---|---|---|
| `examples/stage3d` | 2,2 | 0,8 |
| `examples/animation3d` | 3,2 | 1,2 |
| `examples/lamps3d` (lámparas con sombra) | 4,2 | 1,4 |
| `examples/models3d` (4600 triángulos de terreno con texturas) | 5,9 | 1,3 |
| 45 personajes de 1950 vértices que se mueven | 8,8 | 3,7 |

Para medir el tuyo: `NUVIA_PERF=1` escribe la media y el peor cada 300 imágenes (en Android siempre lo hace, en logcat).

## Verificado

- Windows: los dos renderizadores. Los ejemplos se comparan imagen a imagen con la versión anterior (`NUVIA_SHOT=<png>`,
  `NUVIA_FIXED_STEP=1`), y `tests/draw_test.odin` mira píxeles sueltos.
- Android: GPU, en un Galaxy S25 Ultra (Adreno 830, OpenGL ES 3.2) a 60 imágenes por segundo, también al volver de segundo plano. Perder la
  tarjeta entera solo se ha provocado a propósito, en Windows.
- Linux: Ubuntu dentro de WSL2 (Mesa, por software y con la GPU de Intel). Falta un PC con Linux instalado.
- **Sin verificar**: móviles con OpenGL ES 2 y otras GPU (Mali, PowerVR). macOS: su contexto 3.3 no acepta `#version 120`, así que hoy usa el
  software.

## Lo que falta y lo que no habrá

- Falta: usar la GPU en la vista 3D del editor.
- No entra en los planes: PBR, efectos de cine, luces diferidas, Vulkan ni trazado de rayos. No encajan con el aspecto de Nuvia (suave, legible,
  ligero) ni con móviles modestos.
