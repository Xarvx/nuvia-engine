# Input

## Teclado y acciones
`Input.is_action_pressed/just_pressed/just_released("ui_left")`, `is_key_pressed("A")`, `get_axis`, `get_vector`. Acciones por defecto: `ui_left/right/up/down` (flechas + WASD), `ui_accept` (Enter/Espacio), `ui_cancel` (Esc **y botón Atrás de Android**), `click`.

## Ratón
`Input.mouse_position` (coordenadas del viewport lógico, no de la ventana), `Input.is_mouse_button_pressed(0)`. La acción `click` es el botón izquierdo **o el primer dedo**; `just_pressed`/`just_released` solo son verdaderos en el fotograma del cambio.

## Táctil (multitouch)
El motor procesa los eventos `FINGER*` de SDL y desactiva la conversión automática dedo→ratón de SDL (`SDL_TOUCH_MOUSE_EVENTS=0`), para no duplicar cada toque. El **dedo 0 actúa como ratón** (`mouse_position`, `is_mouse_button_pressed`, `click`), así los juegos hechos para ratón funcionan sin cambios.

| API | Descripción |
|---|---|
| `Input.touch_count` | dedos apoyados ahora |
| `Input.is_touch_down(i)` | el dedo `i` está apoyado |
| `Input.is_touch_just_pressed(i)` / `is_touch_just_released(i)` | cambio ocurrido desde el fotograma anterior (también si pulsar y soltar caben en el mismo fotograma) |
| `Input.get_touch_position(i)` | posición del dedo `i` en coordenadas del viewport |

`i` es el índice de ranura: el primer dedo en apoyarse es el 0, el siguiente libre el 1, etc. (hasta 10). La ranura de un dedo levantado se libera al fotograma siguiente.

`Input.inject_touch(id, x, y, "down" | "move" | "up")` empuja un evento de dedo **real** de SDL (x, y en coordenadas del viewport); sirve para probar táctil sin pantalla táctil (`examples/touch`). Solo con ventana.

## Mando virtual: `Joystick` y `TouchButton`
Dos nodos de **espacio de pantalla** (la cámara no los mueve): su posición global es el centro del control, en píxeles del viewport. Ponlos bajo un `Node2D` en el origen (o directamente bajo la raíz). Se dibujan encima de todo el mundo, semitransparentes, y los captura un dedo al apoyarse y lo conservan hasta soltar (multitouch: stick y botones a la vez). **El ratón también los maneja**, así se prueban en escritorio. Si varios se solapan, gana el último del árbol.

Alimentan el sistema de acciones: `Input.is_action_pressed/just_pressed/just_released`, `get_axis` y `get_vector` ven las acciones virtuales igual que el teclado (`get_vector` es analógico: devuelve la fuerza real del stick, normalizada solo si pasa de 1). Un juego pensado para teclado funciona con el mando sin cambiar código.

| Nodo | Propiedades | Notas |
|---|---|---|
| `Joystick` | `radius` (48), `deadzone` (0.2), `action` = `"izq,der,arriba,abajo"` (def. `"ui_left,ui_right,ui_up,ui_down"`), `color` | se captura dentro de 1,5·radio; salida `value` (Vec2, longitud 0..1, y hacia abajo) y `down`; la zona muerta se reescala para no dar un salto |
| `TouchButton` | `size` (48×48), `text`, `action`, `font_size`, `color` | `down`, señales `pressed` / `released`; sigue pulsado aunque el dedo se salga hasta que lo sueltes |

Una acción cuenta como pulsada con fuerza ≥ 0,35. `Game.touch_available` indica si hay pantalla táctil (para ocultar el mando en escritorio: `get_node("Pad").visible = Game.touch_available`). En el editor se ven y colocan en el viewport (en coordenadas de mundo del editor) y tienen sección en el Inspector; `examples/gamepad` es el ejemplo.

Limitaciones: no hay texturas propias (se dibujan círculos/rectángulos planos), ni joystick flotante (que aparezca donde se toca), ni escalado por pantalla; un clic en un control también llega como `click`.

## Estado de verificación
- `_physics_process` ve cada pulsación (tecla, ratón, mando o control en pantalla) exactamente una vez, a cualquier número de imágenes por segundo: hay un test que lo comprueba de 60 a 240.
- Verificado: eventos inyectados por la cola de SDL en Windows (1 y 2 dedos, mover, soltar, emulación de ratón, `click` de un solo fotograma, conversión ventana→viewport sin escalado).
- Toque muy corto (baja y sube entre dos fotogramas): cuenta como pulsado durante un fotograma y se suelta en el siguiente, para `TouchButton`, `click` e `Input.is_touch_*`.
- Verificado en un Galaxy S25 Ultra (2026-12-22): `TouchButton` con toques enviados por adb (`examples/languages`).
- **Sin verificar**: varios dedos reales a la vez en Android, ni con ventana escalada/letterbox más allá de la conversión de SDL.
- Mando virtual verificado con dos dedos inyectados a la vez (stick + botón), señales `pressed/released`, acciones analógicas y soltar, más una captura de la ventana (y del editor con el Inspector) en Windows. Guardado `.nscn` sin cambios al abrir y guardar.
- Pendiente: gestos (pellizco, deslizar), joystick flotante, texturas para los controles.

## Acciones propias (Ajustes del proyecto ▸ Entrada)

Cada acción es un nombre con una lista de teclas (`Space, Z`). Los nombres de tecla son los de SDL (`Space`, `Left`, `A`, `Left Shift`, `Return`...); el botón "Añadir clave" escucha la próxima tecla que pulses. Se guardan en `project.nuvia` como `input.jump = Space, Z` y funcionan con `Input.is_action_pressed("jump")`, `is_action_just_pressed`, `get_axis`... El autocompletado las ofrece. Las acciones `ui_*` traen teclas por defecto; si las cambias, solo se guardan las que difieren. Los botones/joysticks táctiles siguen alimentando acciones por nombre, también las propias.

## Globales (autoload)

`autoload.Score = score.ks` (o una `.nscn`) en `project.nuvia`, o Ajustes ▸ Globales. Se crean al arrancar, en ese orden, cuelgan de la raíz y **no se destruyen al cambiar de escena** (`Game.change_scene`). Cualquier script las usa por su nombre: `Score.points += 1`, `Score.add(5)`. El nombre lo eliges tú (letras, dígitos y `_`); no puede coincidir con los de Nuvia (`Input`, `Game`, `Audio`, `Sprite2D`...). Ejemplo: `examples/globals`.

`project.nuvia` guarda `format = 1`; un editor antiguo no sabrá leer lo que añadan versiones futuras, y ese número permitirá migrar.

## Mouse buttons and gamepads as actions

The keys of an action (`input.<name> = ...` in `project.nuvia`, or Project settings > Input) can also be mouse buttons and
gamepad buttons or sticks, mixed with keyboard keys:

```
input.jump = Space, Pad A
input.fire = Mouse Left, Pad RT
input.move_left = Left, Pad LStick Left, Pad Left
```

| Names | |
|---|---|
| `Mouse Left`, `Mouse Right`, `Mouse Middle`, `Mouse X1`, `Mouse X2` | mouse buttons (touch also presses `Mouse Left`) |
| `Pad A` `B` `X` `Y` `Back` `Guide` `Start` `LS` `RS` `LB` `RB` `Up` `Down` `Left` `Right` | gamepad buttons (`Pad LS`/`RS` = press the sticks) |
| `Pad LStick Left/Right/Up/Down`, `Pad RStick ...`, `Pad LT`, `Pad RT` | analog: `Input.get_axis` / `get_vector` use the real value (deadzone 0.25); `is_action_pressed` is true past the deadzone |

Controllers are opened when they are plugged in (SDL GameController, so the common Xbox/PlayStation/Switch pads are mapped
the same way). Verified: the names parse and show in the editor, the code compiles and the examples run; **no real gamepad
was tested** (the sticks/buttons polling is unverified on hardware). The editor's "press a key" capture still only takes
keyboard keys: type mouse/pad names in the field.

### Capturing mouse and gamepad buttons

The action's capture button now waits for a keyboard key, a mouse button or a gamepad button / stick direction (Pad A, Pad LStick Left, Mouse Right...). A click on the capture button itself does not count as Mouse Left. Verified: type-checks, the editor opens the Input section and the tests pass; no real mouse press or gamepad was used to capture.
