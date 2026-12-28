<p align="center"><img src="Icon.png" width="160" alt="Nuvia Engine"></p>

# Nuvia Engine

Motor de videojuegos **2D y 3D** (el 3D acaba de nacer) escrito en [Odin](https://odin-lang.org), con su propio lenguaje de scripting **KScript** (sintaxis y tipado a lo Python; nodos, escenas y señales al estilo Godot). Exporta a **Windows, Linux, macOS y Android**.

> Estado: v0.1, en desarrollo activo. Verificado en Windows y en un Android real (Galaxy S25 Ultra); Linux y macOS se compilan por CI pero aún no se han probado en máquinas reales. Ver [docs/EXPORT.md](docs/EXPORT.md).

## Qué incluye
- **KScript**: clases por archivo, `signal`, `match`, tipado verificado en runtime, GC propio ([docs/KSCRIPT.md](docs/KSCRIPT.md), [docs/GC.md](docs/GC.md)).
- **Nodos y escenas** `.nscn`: Node2D, Sprite2D, AnimatedSprite2D, TileMap, Label, Camera2D... y unas escenas dentro de otras ([docs/SCENES.md](docs/SCENES.md)).
- **Sonido** con música larga en poca memoria y sonidos que vienen de un sitio ([docs/AUDIO.md](docs/AUDIO.md)), y animaciones con `Flux` ([docs/FLUX.md](docs/FLUX.md)).
- **Dibujo en 2D**: destellos, luz, lo que está más abajo delante (`y_sort`), píxeles grandes y pantalla completa ([docs/2D.md](docs/2D.md)).
- **Partículas** en 2D y en 3D: fuego, humo, chispas, nieve ([docs/PARTICLES.md](docs/PARTICLES.md)).
- **3D** (primera luz): `Mesh3D` con modelos `.glb`/`.gltf`/`.obj` animados y texturas, `Camera3D`, `Sun3D` con sombras, `Lamp3D`, `Sky3D`, `Vec3`, vista 3D en el editor, mezclable con UI 2D: [docs/3D.md](docs/3D.md). Cómo pensamos Nuvia: [docs/IDENTITY.md](docs/IDENTITY.md).
- **Física 2D** con Box2D (ejemplos `physics2d` y `slopes`) (`ColorRect`/`Sprite2D` con `body`, tiles, rampas, rebotes): [docs/PHYSICS.md](docs/PHYSICS.md).
- **Física 3D** con Jolt: `Mesh3D` con `body`, `Walker3D`, `Zone3D`, `Joint3D`, capas, `Physics3D.raycast`: [docs/PHYSICS3D.md](docs/PHYSICS3D.md).
- **Editor visual** en diez idiomas (árbol, vistas 2D y 3D, inspector, editor de código, depurador, pintura de `TileMap`): [docs/EDITOR.md](docs/EDITOR.md).
- **Entrada**: teclado, ratón, mandos y varios dedos; botones y joystick en la pantalla, y menús que se manejan con todo ello (`TouchButton`, `Joystick`, `Menu`): [docs/INPUT.md](docs/INPUT.md).
- **Exportación** por plantillas + pack `.npk`; APK de Android generado sin Gradle.

## Empezar

Requisitos para compilar: [Odin](https://github.com/odin-lang/Odin/releases) (probado con `dev-2026-12`), y en Windows MSVC Build Tools 2022 + Windows SDK.

```powershell
.\build.ps1                          # build\nuvia.exe
build\nuvia.exe run examples\hello   # ejecutar un proyecto
build\nuvia.exe run examples\lamplighter   # un juego entero en 2D: aguantar una noche con cientos de sombras alrededor
build\nuvia.exe run examples\sparks        # y otro en 3D
build\nuvia.exe edit examples\platformer   # abrir el editor
build\nuvia.exe new MiJuego
build\nuvia.exe check examples\hello  # busca errores en scripts, escenas y ajustes sin ejecutar nada
.\build.ps1 -Test                    # pruebas del motor, del lenguaje y de los ejemplos
.\build.ps1 -TestEditor              # pruebas del editor, usado como lo haría una persona
```

Exportar (docs/EXPORT.md; las plantillas se descargan de [Xarvx/nuvia-export-templates](https://github.com/Xarvx/nuvia-export-templates)):

```powershell
build\nuvia.exe export windows examples\sparks               # un .exe con el icono y el nombre del juego
build\nuvia.exe templates install all                        # para los otros sistemas
build\nuvia.exe export android examples\gamepad --install    # APK al móvil conectado por adb
build\nuvia.exe export android examples\sparks --aab --key mi.keystore   # lo que pide Google Play
```

`nuvia help` dice todo lo que se le puede pedir, y `nuvia help export` lo de una orden.

## Estructura

```
src/command/    lo que se le pide a `nuvia`: jugar, crear, comprobar, exportar, plantillas
src/engine/     núcleo: nodos, escenas, render SDL2, física, audio, input, bindings KScript
src/kscript/    lenguaje: lexer, parser, intérprete, GC (no depende del motor)
src/editor/     editor visual (microui)
src/android/    punto de entrada de la plantilla Android
tools/          scripts para construir plantillas/iconos
examples/       proyectos de ejemplo
docs/           documentación
tests/          pruebas del motor, de KScript y del editor
```

## Licencia
[zlib](LICENSE). Terceros incluidos: SDL2 (zlib), stb (dominio público/MIT) y las fuentes IBM Plex del editor (SIL OFL 1.1, `src/editor/fonts/OFL.txt`).
Los dibujos de `examples/lamplighter` se hicieron con Retro Diffusion y no pueden usarse para entrenar modelos (`examples/lamplighter/art/ORIGIN.txt`).
