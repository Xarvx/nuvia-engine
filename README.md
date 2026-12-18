<p align="center"><img src="Icon.png" width="160" alt="Nuvia Engine"></p>

# Nuvia Engine

Motor de videojuegos **2D** (3D en el futuro) escrito en [Odin](https://odin-lang.org), con su propio lenguaje de scripting **KScript** (sintaxis y tipado a lo Python; nodos, escenas y señales al estilo Godot). Exporta a **Windows, Linux, macOS y Android**.

> Estado: v0.1, en desarrollo activo. Verificado en Windows y en un Android real (Galaxy S25 Ultra); Linux y macOS se compilan por CI pero aún no se han probado en máquinas reales. Ver [docs/EXPORT.md](docs/EXPORT.md).

## Qué incluye
- **KScript**: clases por archivo, `signal`, `match`, tipado verificado en runtime, GC propio ([docs/KSCRIPT.md](docs/KSCRIPT.md), [docs/GC.md](docs/GC.md)).
- **Nodos y escenas** `.nscn`: Node2D, Sprite2D, AnimatedSprite2D, TileMap, Label, Camera2D, colisiones AABB (Area2D / StaticBody2D / CharacterBody2D), audio, tweens.
- **Editor visual** (árbol, viewport con gizmos, inspector, editor de código con resaltado, pintura de TileMap, undo/redo): [docs/EDITOR.md](docs/EDITOR.md).
- **Táctil**: multitouch y mando virtual (`Joystick`, `TouchButton`): [docs/INPUT.md](docs/INPUT.md).
- **Exportación** por plantillas + pack `.npk`; APK de Android generado sin Gradle.

## Empezar

Requisitos para compilar: [Odin](https://github.com/odin-lang/Odin/releases) (probado con `dev-2026-12`), y en Windows MSVC Build Tools 2022 + Windows SDK.

```powershell
.\build.ps1                          # build\nuvia.exe
build\nuvia.exe run examples\hello   # ejecutar un proyecto
build\nuvia.exe edit examples\platformer   # abrir el editor
build\nuvia.exe new MiJuego
.\build.ps1 -Test                    # tests de KScript
```

Exportar (las plantillas se descargan de [Xarvx/nuvia-export-templates](https://github.com/Xarvx/nuvia-export-templates)):

```powershell
build\nuvia.exe templates install all
build\nuvia.exe export android examples\gamepad --install    # APK al móvil conectado por adb
```

## Estructura

```
src/            CLI (main), exportadores, plantillas
src/engine/     núcleo: nodos, escenas, render SDL2, física, audio, input, bindings KScript
src/kscript/    lenguaje: lexer, parser, intérprete, GC (no depende del motor)
src/editor/     editor visual (microui)
src/android/    punto de entrada de la plantilla Android
tools/          scripts para construir plantillas/iconos
examples/       proyectos de ejemplo
docs/           documentación
tests/          tests de KScript
```

## Licencia
Aún sin licencia definida; todos los derechos reservados hasta que se añada una. SDL2 (zlib) y stb (dominio público) se redistribuyen en las plantillas.
