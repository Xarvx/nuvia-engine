# Render por GPU: cómo lo vamos a plantear

Estado: **fase 0 hecha** (la costura); el backend GL todavía no existe. Lo escribimos antes para no pintarnos en una esquina.

## Dónde estamos

- **2D**: ya va por GPU. Todo pasa por `SDL_Renderer` (Direct3D / OpenGL / OpenGL ES / Metal según plataforma) con `RenderGeometry`
  (quads, discos, tiles, texto, mandos táctiles). Sólo cae a software si no hay aceleración.
- **3D**: rasterizador **por software** (`engine/render3d.odin`) que escribe en un buffer de CPU y lo sube cada frame como textura.
  Es lo que explica el coste en móviles flojos. Lo bueno: es igual en todas las plataformas, sin drivers, y sirve en el CI sin pantalla.

Así que el trabajo real es el 3D (y que 2D y 3D convivan en la misma GPU).

## Qué ofrece Godot y qué nos llevamos

| Godot | Idea | Para Nuvia |
|---|---|---|
| Compatibility (OpenGL 3.3 / GLES 3 / WebGL2) | Un solo pase, pocas luces, funciona en todo | **El primer objetivo.** Cubre Windows, Linux, Android y (más adelante) web |
| Mobile (Vulkan, un pase) | Pocas luces por objeto, ahorra ancho de banda | Sólo si GL se queda corto en móviles |
| Forward+ (Vulkan, luces en clusters) | Muchas luces, efectos caros | No lo necesitamos: nuestro aspecto es suave/toon (`docs/IDENTITY.md`) |

No copiamos los tres: **software + GL** y, si algún día hace falta, un tercero (Vulkan). Lo que sí copiamos es la idea de que sea
una opción del proyecto, no del código del juego: `renderer = "auto" | "gl" | "software"` en `project.nuvia`. `auto` = `gl` en Android,
`software` en el resto (`AUTO_BACKEND` en `render_scene.odin`).

## API gráfica: por qué OpenGL primero

1. Es el único que corre igual en Windows, Linux, Android (GLES 3.0, Android 5+) y macOS (obsoleto pero funcional), y en web luego.
2. SDL2 ya crea el contexto; Odin trae `vendor:OpenGL`. Sin dependencias nuevas.
3. Un subconjunto común GL 3.3 core / GLES 3.0 (mismos shaders con una cabecera `#version` distinta) evita escribir dos backends.
4. Vulkan/wgpu: más potencia pero mucho más código y binarios más grandes; no aporta a nuestro estilo visual. Queda como opción futura.

Riesgo conocido a verificar pronto: que `vendor:OpenGL` cargue bien el subconjunto GLES en Android (si no, un cargador propio de ~40 funciones).

## La pieza clave: una costura entre escena y render

Hoy `render3d.odin` recorre el árbol y rasteriza. Antes de escribir nada de GPU hay que **separar** esas dos cosas:

```
árbol de nodos --(extraer)--> Escena de render --(consumir)--> backend
                              cámara, luz solar, cielo/niebla,   software (el de hoy)
                              lista de mallas (forma, matriz,    gl (nuevo)
                              color, material)
```

- Paso sin cambios visibles: el rasterizador actual pasa a leer la «escena de render» en vez del árbol. Es verificable con
  capturas (`NUVIA_SHOT`) antes/después.
- Mismas formas básicas (caja, esfera, plano, cilindro, cono): se generan una vez como buffers de vértices en GL.
- El backend software **se queda**: CI sin GPU, tests deterministas, equipos sin drivers decentes y como referencia visual.

## Fases

0. **Costura** (arriba) + opción `renderer` en el proyecto. Sin cambios visibles. **HECHO**: `engine/render_scene.odin` define
   `Render_Scene` (cámara, `Lighting`, lista de `Render_Mesh`) y `extract_render_scene`; `render3d.odin` sólo consume eso
   (`render_software`). `renderer = "auto" | "software"` en `project.nuvia` (`"gl"` avisa y cae a software). Comprobado: una
   escena fija (`tests/render3d`) da una captura idéntica byte a byte antes y después (`NUVIA_SHOT`, 30 frames).
   Para comparar tras tocar el render: `$env:NUVIA_QUIT_AFTER_FRAMES=30; $env:NUVIA_SHOT="a.png"; build\nuvia.exe run tests\render3d`
   y `Get-FileHash` (la escena no tiene scripts ni tiempo: es determinista).
1. **Backend GL 3D** — **HECHO en Windows** (`engine/render_gl.odin`, `renderer = "gl"`): ver «Estado de la fase 1» abajo. Un pase hacia delante, sol + ambiente + niebla + cielo, `bands` (toon) en el shader, suavizado de bordes
   (MSAA en un FBO, o el filtro actual como pasada). Objetivo: mismo aspecto que el software. Comparar capturas.
2. **2D sobre el mismo contexto**: hoy `SDL_Renderer` y un contexto GL propio no se llevan bien. Dos caminos:
   - (a) forzar el driver OpenGL de `SDL_Renderer` y dibujar el 3D entre `SDL_RenderFlush`, restaurando estado (rápido, frágil), o
   - (b) un *batcher* 2D propio en GL (un shader, un buffer dinámico) que sustituya a `RenderGeometry` (limpio; hay unos 6 sitios que
     lo usan: sprites, discos, tiles, texto, mandos, editor).
   Recomendación: **(b)**, dejando `SDL_Renderer` sólo para el backend software.
3. **Editor**: su viewport pinta el motor dentro del `SDL_Renderer` del editor. Con GL, el viewport 3D se dibuja en un FBO que se
   muestra como textura; el editor puede seguir en `SDL_Renderer` hasta que haga falta moverlo.
4. **Lo que sólo tiene sentido en GPU**: luces puntuales, sombras (mapa de sombras del sol), texturas y mallas importadas,
   más resolución en móvil sin perder FPS.

## Cosas a decidir / medir antes de empezar

- Medir el coste real del 3D por software en un móvil de gama media (`NUVIA_PERF=1`) para saber cuánta urgencia hay.
- Verificar GLES en Android con un triángulo mínimo (antes de portar nada).
- GPU en el CI: en Linux se puede con Mesa (`llvmpipe`) bajo Xvfb; Windows/macOS sólo compilan. Android: lo prueba una persona.
- Pérdida de contexto en Android (al ir a segundo plano hay que recrear buffers y texturas): diseñar los recursos GPU como
  «recreables» desde el principio.
- Aspecto: los degradados/toon del software son exactos; en GL hay que igualarlos (mismas fórmulas en el shader).

## Qué NO vamos a hacer (por ahora)

PBR, post-proceso estilo cine, deferred, Vulkan, ray tracing. No encajan con la identidad (suave, legible, ligero) ni con móviles flojos.

## Estado de la fase 1 (backend GL 3D)

`renderer = "gl"` en `project.nuvia` (también en Project settings). Se eligió el camino (a) de la fase 2 en versión mínima:

- Con `gl`, `SDL_Renderer` se crea con su driver **OpenGL** (`SDL_HINT_RENDER_DRIVER`), así el 2D no cambia y hay un contexto GL activo.
  Si el driver no es GL (o falta GL 3.0) avisa y usa el software.
- Cada frame: `SDL_RenderFlush`, dibujar el 3D en un FBO propio (MSAA x4 si `smooth_edges`, resuelto con `glBlitFramebuffer`)
  **directamente en una textura de SDL** (`SDL_GL_BindTexture` da su id GL, que se engancha al FBO) y mostrarla con `RenderCopyEx`
  (volteo vertical). Sin lectura a CPU. Se guarda y restaura el estado GL tocado (FBO, programa, buffers, viewport,
  depth/cull/blend/scissor, máscara de profundidad, color de limpieza, textura enlazada).
- Sombras y lámparas (`engine/light3d.odin`): el mapa de sombras es una textura RGBA8 de 1024x1024 con la altura empaquetada (vale
  en OpenGL ES 2, que no garantiza texturas de profundidad); el *fragment shader* lo consulta y suma hasta 8 lámparas por malla.
- Sombras de lámparas: hasta 4 mapas de seis caras en una sola textura RGBA8 (`gl_lamp_pass`), con las fórmulas de `lamp_shadow` en `light3d.odin`.
- Mismas fórmulas que el software, en el *vertex shader* (GLSL 1.20): sol, ambiente hemisférico, niebla, `bands` toon; el cielo es un
  quad con el mismo degradado suavizado. Geometría = las mismas primitivas (`get_mesh`).
- El editor sigue con el software (su viewport 3D no usa GL todavía).

Medido en esta máquina (Intel HD 630, Windows): `examples/stage3d` 44.8 ms/frame (software, 23 fps) → **8.4 ms (GL, 120 fps)**;
`examples/physics3d` 46.4 → 8.4 ms. Diferencia con el software en `tests/render3d`: 0.15/255 de media por canal; 1385 de 230400
píxeles difieren >12 (bordes, donde MSAA no es igual que el filtro del software).

La captura con la ruta sin lectura a CPU es idéntica byte a byte a la que tenía con lectura.

**Android: verificado** en un Galaxy S25 Ultra (Adreno 830, OpenGL ES 3.2) con `examples/lamps3d`: 60 fps y **0,86 ms de CPU por
imagen, frente a 11 ms del software**; colores, 2D encima, salir a inicio y volver. Diferencias con el escritorio: GLSL ES 1.00,
`glClearDepthf`, textura ABGR (SDL intercambia rojo y azul en las ARGB) y restaurar los atributos 0 y 1, que SDL deja activos.
En OpenGL ES 2 se dibuja sin MSAA y con profundidad de 16 bits.

**Sin verificar:** móviles con OpenGL ES 2 y otras GPU (Mali, PowerVR). Linux: verificado en Ubuntu dentro de WSL2 (Mesa, por software y con la GPU de Intel); falta un PC con Linux instalado. macOS: su contexto 3.3 core no acepta `#version 120` (haría falta `#version 150`
y VAO). Pendiente: fase 2 (batcher 2D propio) y usarlo en el editor.
