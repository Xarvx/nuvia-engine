# Box2D para Nuvia (Physics2D)

Nuvia usa Box2D 3.2 (MIT) mediante `vendor:box2d` de Odin. Las librerías necesarias:

| Plataforma | Librería | Cómo se obtiene |
|---|---|---|
| Windows | `vendor/box2d/lib/box2d_windows_amd64.lib` | viene con Odin |
| macOS | `vendor/box2d/lib/box2d_darwin.a` | viene con Odin |
| Linux x86-64 | `vendor/box2d/lib/box2d_other_amd64.a` | ejecutar `vendor/box2d/build_box2d.sh` (el CI de plantillas debe hacerlo antes de compilar) |
| Android arm64 | `vendor/box2d/lib/box2d_other.a` | `tools/box2d/build_android.ps1 -Src <box2d-3.2.0>` (NDK) |

(`vendor/` es la carpeta del SDK de Odin, fuera de este repositorio.) Sin la librería de la plataforma, Odin aborta la
compilación con un mensaje que lo indica.
