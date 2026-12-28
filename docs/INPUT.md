# Entrada: teclas, ratón, dedos, mandos, botones y menús

Un juego pregunta por **acciones** (`"jump"`) y no por teclas. Así el mismo código vale para un teclado, un mando y los botones de la
pantalla de un móvil.

## Acciones

```
if Input.is_action_just_pressed("jump"):
    velocity.y = -400
position += Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down") * 200 * delta
```

| Función de `Input` | |
|---|---|
| `is_action_pressed(acción)` | está pulsada |
| `is_action_just_pressed(acción)`, `is_action_just_released(acción)` | acaba de pulsarse o de soltarse. En `_physics_process`, desde el paso anterior: no se pierde ni se repite ninguna, vaya a los fotogramas que vaya |
| `get_axis(menos, más)` | de -1 a 1. Con un stick, lo que esté inclinado |
| `get_vector(izquierda, derecha, arriba, abajo)` | lo mismo en las dos direcciones, con una longitud de 1 como mucho |

Estas las tiene cualquier juego:

| Acción | Teclado y ratón | Mando |
|---|---|---|
| `ui_left` `ui_right` `ui_up` `ui_down` | flechas y WASD | cruz y stick izquierdo |
| `ui_accept` | Enter, Espacio | A |
| `ui_cancel` | Esc (y el botón Atrás de un móvil) | B |
| `click` | botón izquierdo, o el primer dedo | |

Las del juego se escriben en *Ajustes del proyecto ▸ Entrada*, o en `project.nuvia`. Cada una lleva las teclas que se quiera; las de
arriba se pueden cambiar igual:

```
input.jump = Space, Pad A
input.fire = Mouse Left, Pad RT
```

Preguntar por una acción que no existe se avisa una vez, con la más parecida.

### Cómo se llaman las teclas

- **Teclado**: `A`, `Space`, `Return`, `Escape`, `Left`, `Left Shift`, `F1`... Son los nombres de SDL, y dicen el sitio de la tecla en un
  teclado inglés: `W` es la misma tecla en uno francés, aunque ahí ponga Z.
- **Ratón**: `Mouse Left`, `Mouse Right`, `Mouse Middle`, `Mouse X1`, `Mouse X2`. El primer dedo también es `Mouse Left`.
- **Mando**: `Pad A`, `B`, `X`, `Y`, `Back`, `Guide`, `Start`, `LB`, `RB`, `Up`, `Down`, `Left`, `Right`, y `Pad LS`, `Pad RS` al apretar los
  sticks. Los que van poco a poco: `Pad LStick Left` (`Right`, `Up`, `Down`), `Pad RStick ...`, `Pad LT`, `Pad RT`.

En los ajustes no hace falta saberlos: el botón de la derecha de cada acción espera a que se pulse algo y lo escribe.

Los mandos se abren al enchufarlos, y los de Xbox, PlayStation y Switch tienen los botones en el mismo sitio. Todos los mandos valen por uno.

## Teclas y ratón sin acciones

| | |
|---|---|
| `Input.is_key_pressed("F3")` | una tecla, o cualquiera de los nombres de arriba |
| `Input.is_mouse_button_pressed("right")` | `"left"`, `"right"`, `"middle"`, `"x1"`, `"x2"`, o su número desde 0 |
| `Input.mouse_position` | en píxeles del juego, no de la ventana |
| `Input.mouse_delta` | cuánto se ha movido desde el fotograma anterior |
| `Input.mouse_mode` | `"visible"`, `"hidden"`, `"confined"` (no sale de la ventana), `"captured"` (no se ve y no tiene fin: para girar una cámara) |

## Dedos

El **primer dedo es también el ratón** (`mouse_position`, `click`), así que un juego hecho para ratón funciona con el dedo sin cambios.

| | |
|---|---|
| `Input.touch_count` | cuántos hay apoyados |
| `Input.is_touch_down(i)` | el dedo `i` está apoyado. El primero es el 0; hasta 10 |
| `Input.is_touch_just_pressed(i)`, `is_touch_just_released(i)` | acaba de apoyarse o de levantarse, aunque haya hecho las dos cosas entre dos fotogramas |
| `Input.get_touch_position(i)` | dónde, en píxeles del juego |
| `Input.is_touch_free(i)` | está apoyado y no es de ningún botón ni joystick de la pantalla |

`Game.touch_available` dice si hay pantalla táctil. Para probar sin tener una, `Input.inject_touch(id, x, y, "down")` (o `"move"`, `"up"`)
hace lo mismo que un dedo de verdad (`examples/touch`).

## Botones y joystick en la pantalla

`TouchButton` y `Joystick` se ven y se tocan en su sitio de la **pantalla**, vaya donde vaya la cámara. Su posición es la de su centro.
Un dedo que se apoya en uno se queda con él hasta que se levanta, así que se pueden usar varios a la vez. El ratón también los maneja.
Donde hay dos, manda el que se ve encima.

Alimentan las acciones: un juego de teclado funciona con ellos sin cambiar su código.

| `TouchButton` | |
|---|---|
| `text`, `font_size`, `font`, `text_color` | lo que pone. Si no cabe, sale más pequeño |
| `size` | su tamaño. `Vec2(0, 0)` = el de su imagen |
| `texture`, `texture_down` | su imagen, y la de cuando está pulsado. Sin la segunda, se oscurece |
| `border` | cuántos píxeles del borde de la imagen no se estiran: la misma sirve para botones de cualquier tamaño (también en `Sprite2D`) |
| `color` | sin imagen, el suyo; con ella, el que la tiñe |
| `action` | las acciones que pulsa, separadas por comas |
| `down`, señales `pressed` y `released` | sigue pulsado aunque el dedo se salga, hasta que se levanta |

| `Joystick` | |
|---|---|
| `radius`, `deadzone` | lo que mide, y cuánto hay que moverlo para que cuente (de 0 a 0.95) |
| `area` | un rectángulo alrededor: al tocar en cualquier punto de él, el joystick va al dedo |
| `texture`, `texture_stick` | la imagen del fondo y la de la palanca |
| `action` | cuatro acciones: `"izquierda,derecha,arriba,abajo"`. Sin decir nada, las `ui_*` |
| `value`, `down` | hacia dónde está (`Vec2`, de longitud 1 como mucho) |

Los dos tienen `enabled`: con `false` se ven apagados y no hacen nada. Giran y crecen con su `rotation` y su `scale`, y se tocan donde se ven.
Lo que toca un control **no es un click para el juego**: disparar con `click` y tener un botón de pausa no se estorban.
Para que solo salgan donde hay pantalla táctil: `$Pad.visible = Game.touch_available`. Ejemplos: `examples/gamepad` y `examples/menus`.

## Menús

Un `Menu` coloca los `TouchButton` que tiene dentro y deja elegir uno con las flechas y Enter, con un mando, con el dedo o con el ratón.

```
[Menu] Main
    position = Vec2(480, 230)
    [TouchButton] Play
        size = Vec2(260, 56)
        text = "Jugar"
    [TouchButton] Quit
        size = Vec2(260, 56)
        text = "Salir"
```

```
func _ready():
    $Main.chosen.connect(self.on_chosen)

func on_chosen(button):
    match button.name:
        "Play":
            Game.change_scene("level.nscn")
        "Quit":
            Game.quit()
```

| `Menu` | |
|---|---|
| `columns`, `gap` | cuántas columnas, y cuánto hay entre un botón y otro. Los que están ocultos no dejan hueco. La primera fila va donde está el menú |
| `picked` | el botón que se pulsaría ahora con Enter. Se puede cambiar; `null` = el primero |
| `picked_color` | de qué color se ve ese |
| `alone` | mientras se ve, lo que está debajo no se puede tocar: para una pausa o una pregunta |
| `chosen(botón)` | se ha elegido uno. Con el dedo o el ratón, al levantarlo encima: si antes se sale, no elige nada |
| `moved(botón)` | las flechas o el ratón han pasado a otro. Para un sonido |
| `back()` | Esc, B o el botón Atrás de un móvil. Si nadie la escucha, la tecla es para el juego |

- Los que están con `enabled = false` se saltan. Después del último viene el primero, y una flecha que no se suelta sigue pasando.
- **La tecla que usa un menú es solo suya** hasta que se suelta: el Espacio que elige *Seguir* no hace saltar al personaje, ni el Esc que
  cierra la pausa la vuelve a abrir.
- Si se ven varios, las teclas son del último del árbol, que es el que está encima, o del último por el que ha pasado el ratón.
- Con el juego en pausa los menús y los botones siguen funcionando. Lo que se para es el `_process` de su script, si lo tienen, salvo con
  `while_paused = true` (docs/SAVE.md).
- Puede llevar dentro otras cosas, como un fondo o un título: se quedan en la pantalla con él.

En el editor, *Añadir un botón* pone uno más como el último, y al arrastrar un botón se mueve el menú entero.
`examples/menus` tiene uno de inicio, uno con los niveles, una pregunta y una pausa; `examples/sparks`, los de un juego en 3D.

## El botón Atrás de un móvil

Para el juego es la tecla Esc: vale para `ui_cancel`, para `back()` y para cualquier acción que lleve `Escape`. Si en el juego nadie
pregunta por Esc, hace lo mismo que en cualquier otra aplicación, que es salir de ella.

## Qué está comprobado

Hay pruebas automáticas de los toques, los controles y los menús, y de que ninguna pulsación se pierde ni se repite de 60 a 240 imágenes
por segundo. En un Android de gama alta se han probado los `TouchButton`.

**Sin verificar** en un aparato de verdad: un mando (los botones, los sticks y los menús con él), varios dedos a la vez, los menús con el
dedo y el botón Atrás de Android.
