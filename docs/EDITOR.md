# El editor

```powershell
build\nuvia.exe edit                    # la lista de proyectos
build\nuvia.exe edit examples\hello     # un proyecto
```

Sin carpeta se abre la **lista de proyectos**: buscar, abrir, fijar arriba, quitar de la lista, borrar del disco, crear uno nuevo (vacío o con
un pequeño ejemplo) y abrir una carpeta que ya tiene `project.nuvia`. También con el teclado: se escribe para buscar, `↑` y `↓` eligen, `Enter`
abre y `Esc` vuelve atrás. *Archivo > Volver al listado de proyectos* regresa a ella.

## La ventana

| Parte | Para qué |
|---|---|
| Barra de arriba | Los menús y los botones de jugar, pausar y parar |
| Pestañas | **2D**, **3D**, **Script** e **Idiomas**, y a su derecha las escenas abiertas |
| Escena | El árbol de nodos |
| Archivos | Los archivos del proyecto |
| Inspector | Lo que tiene el nodo elegido |
| Consola | Salida del juego, problemas, eventos, edición en vivo y depurador |

Las barras finas entre los paneles se arrastran.

## Los ajustes del editor

*Ver > Ajustes del editor...*, `Ctrl+,` o la rueda dentada de la lista de proyectos. Lo que se cambia se ve en el momento:

| Ajuste | Qué hace |
|---|---|
| Tamaño de la letra | La de todo el editor, de 80 % a 140 %. Las filas, los paneles y los botones crecen lo justo para que quepa |
| Tamaño de todo | Letra, iconos y espacios a la vez, de 100 % a 200 % (`Ctrl +`, `Ctrl -`, `Ctrl 0`) |
| Oscuro o claro, y color de lo elegido | Las vistas 2D y 3D se quedan como están: ahí se ve el juego |
| Idioma | El del editor, no el del juego |
| Código | Tamaño y grosor de su letra, si ofrece nombres al escribir y si cierra solo los paréntesis y las comillas |
| Edición | Si un número se escribe con un clic o con dos, si al editar se elige el valor entero, y la cuadrícula de la vista 2D |
| Guardar por sí solo | Nunca, al ir a otra ventana, o también cada minuto |
| Abrir cada proyecto como se dejó | Las escenas, los scripts y la pestaña que estaban abiertos |

La flecha de al lado de un ajuste lo deja como estaba al principio. Todo se recuerda en `~/.nuvia/editor.txt`.

**Si el editor se cierra sin querer** (se va la luz, falla algo), lo que no estaba guardado no se pierde: se guarda aparte cada pocos segundos
y se ofrece al volver a abrir el proyecto. Vuelve como cambios sin guardar, que se pueden deshacer.

## El árbol

- Un clic elige; `Ctrl+clic` suma o quita y `Shift+clic` elige un tramo. `F2` o doble clic cambian el nombre.
- Arrastrar una fila la pone antes, después o dentro de otra. El nodo se queda en su sitio de la pantalla aunque cambie de padre.
- `Ctrl+D` duplica, `Supr` borra, `Ctrl+C` / `Ctrl+X` / `Ctrl+V` copian, cortan y pegan, también en otra escena u otro proyecto.
- Cada fila tiene un **ojo** (ocultar) y un **candado** (que no se elija ni se mueva sin querer desde la vista), y un botón si tiene script.
- El clic derecho ofrece todo lo que se puede hacer con el nodo. Arriba se puede filtrar por el nombre. Lo que se elige en una vista o en el
  buscador se enseña también aquí.
- **Añadir un nodo**: `+` o `Ctrl+A`. Se busca por nombre o por lo que hace, con las flechas y `Enter`; la estrella lo guarda entre los favoritos.
- Un nodo en azul es otra escena, con todo lo que tiene dentro: ver [SCENES.md](SCENES.md).

## La vista 2D

| Tecla | Herramienta | Con `Shift` |
|---|---|---|
| `Q` | Mano: mueve la vista, no toca nada | |
| `W` | Mover | |
| `E` | Girar | de 15° en 15° (también con el imán) |
| `R` | Escalar | |
| `B` | Pintar en un `TileMap`; `Ctrl` toma el tile que hay ([TILEMAP.md](TILEMAP.md)) | borra |

- La rueda acerca; el botón central, el derecho o `Espacio` y arrastrar mueven la vista. `F` encuadra lo elegido con todo lo que tiene
  dentro, y sin nada elegido, lo que enseña el juego.
- Arrastrar en un sitio vacío elige todo lo que toca el rectángulo. `Shift+clic` o `Ctrl+clic` suman uno, o lo quitan.
- Con **varios elegidos** se mueven juntos, y giran y crecen a la vez, cada uno en su sitio. `Esc` antes de soltar deja todo como estaba.
- Las flechas empujan lo elegido un píxel, o un paso del imán si está puesto; con `Shift`, más.
- El **imán**, abajo a la izquierda, ajusta a una cuadrícula de 4 a 64 px. `Ctrl` lo invierte mientras se arrastra. Sin él, lo que se
  arrastra queda en un píxel entero.
- Los botones de un `Menu` los coloca él: al arrastrar uno, o con las flechas, se mueve el menú. *Añadir un botón* está en su inspector.
- Las partículas del nodo elegido se mueven como en el juego; las demás, quietas ([PARTICLES.md](PARTICLES.md)).
- Los puntos de un `Shape2D` de tipo polígono se arrastran; `Ctrl+clic` en un borde añade uno y en un punto lo quita.

## La vista 3D

- Arrastrar con el botón derecho gira alrededor, con el central desplaza, y la rueda acerca. Con la Mano (`Q`) se hace con el izquierdo, y
  `Shift` para desplazar. `F` mira lo elegido, o toda la escena.
- Mover, girar y escalar tienen tiradores en los ejes. `Ctrl` ajusta a pasos fijos, y al girar `Shift` va de 15° en 15°. Con varios
  elegidos, como en la 2D.
- La dibuja la tarjeta gráfica, con todos los píxeles de la pantalla o, si la escena es muy pesada, con los que den tiempo. Si en tu equipo se
  viera mal: *Project settings*, *Display*, *3D renderer*: `software` ([RENDER.md](RENDER.md)).
- Lo que no tiene dibujo se ve por sus líneas, y por ellas se elige: una zona con su forma, un personaje con su cápsula; las cámaras, las
  luces y las juntas tienen una marca. Desde lejos, cada cuadro del suelo vale 5 unidades, o 25.

Ver [3D.md](3D.md).

## El inspector

- **Números**: arrastrar hacia los lados los cambia (`Shift` despacio, `Ctrl` deprisa). Un clic deja escribir, también cuentas: `64 * 3`.
  `Esc` deja lo que había.
- **Colores**: el cuadro abre el selector; al lado se escribe `#RRGGBB` o `#RRGGBBAA`.
- **Archivos y nodos**: el botón de al lado del campo enseña los que valen; se escribe parte del nombre y `Enter` elige. También se pueden
  arrastrar hasta su campo.
- Con varios nodos elegidos, lo que se cambia va a todos los que tienen esa propiedad.
- La **flecha** junto a un nombre dice que ese valor no es el de su escena, o el de fábrica de una variable del script, y lo devuelve.
- **Arrastrar el nombre** de una propiedad al código escribe cómo se lee: `position`, `$Player.position` o, con `Ctrl`, la declara
  arriba con `@ready`.

## Los archivos

- Un clic abre una escena o un script, y una imagen, un modelo o una letra se los da al nodo elegido.
- Las imágenes se ven en pequeño en la lista y, con el puntero encima, en grande, con sus píxeles y lo que ocupan. Los sonidos tienen un botón
  para oírlos.
- **Soltar archivos del explorador del sistema** los copia en el proyecto: en la carpeta donde caen o, si caen en la vista, en el inspector o en
  el código, donde ya estén los de su clase, y además hacen lo mismo que los de la lista. Una carpeta viene entera, y un modelo con las texturas
  que nombra. Si ya hay otro con ese nombre, pregunta si reemplazarlo (el de antes va a la papelera) o conservar los dos. De un formato que
  Nuvia no lee, dice en cuál guardarlo. Una carpeta con su `project.nuvia` se abre en otra ventana.
- Arrastrados a la vista crean su nodo: una imagen, un `Sprite2D`; un modelo, un `Mesh3D`; una escena, una copia suya. Soltados en un nodo o
  en el inspector, se le dan. Soltados en el código, escriben su ruta.
- Renombrar o mover un archivo o una carpeta corrige también las escenas, los scripts y los ajustes que lo nombran. Un modelo se lleva sus
  texturas, salvo que otro también las use.
- *Quién lo usa*, con el clic derecho, enseña cada línea que lo nombra y lleva a ella. En una carpeta, las que nombran algo de lo que tiene.
- Borrar pregunta antes y dice en cuántos sitios se nombra. Lo borrado va a la papelera del sistema.
- Lo que solo sirve para hacer el juego se puede **dejar fuera** de él con el clic derecho, y se ve apagado ([cómo funciona](EXPORT.md#dejar-archivos-fuera-del-juego)).
- **Cambios desde fuera**: si otro programa cambia una imagen, un modelo, un script, una escena o `project.nuvia`, el editor lo ve. Si aquí
  también había cambios sin guardar, avisa antes de pisar nada.

## El código

- Completa mientras se escribe (`Ctrl+Espacio` lo pide): lo del motor, lo del propio script, las rutas de nodos, las acciones y los archivos.
  Detrás de un punto sale lo que tiene lo de antes: el editor sabe qué es `$Player/Body`, `velocity.normalized()` o un global del proyecto.
- Al escribir una llamada se ve encima qué recibe, y qué toca ahora.
- `F12` o `Ctrl+clic` llevan a donde se declara un nombre, en este script o en otro; a un nodo, en su escena; o a un archivo.
- `F2` le cambia el nombre a una variable, una función o una señal **en todos los sitios**: su script, los demás y las escenas que le dan valor.
  Mira qué es cada nombre, no solo cómo se escribe: otra variable que se llame igual se queda como está, y si el nombre nuevo ya significa otra
  cosa en algún sitio, dice dónde y no toca nada. De `algo.vida` puede no saberse antes de jugar qué es `algo`: entonces pregunta. Con
  `Shift+F12` se ven todos esos sitios sin cambiar nada.
- Con el puntero sobre un nombre sale su ficha. Las funciones propias también tienen: basta escribir comentarios `##` encima.

  ```
  ## Mueve el nodo en una dirección
  ## Uso: {mover(Vec2(1, 0), 2.0)}
  func mover(dir, cantidad = 1.0):
      position += dir * cantidad
  ```

- Dos segundos después de escribir se revisa: rojo = error, amarillo = aviso, azul = nota. La lista está en *Problemas*, y un clic en la barra
  de debajo del código lleva al siguiente. También se avisa de una función que nadie llama y parece del motor (`_proces`, `_Ready`).
- Un script de otro programa puede venir en UTF-8, en UTF-16 o con las letras de Windows: se lee bien, y aquí se guarda en UTF-8.
- Al buscar, `Aa` distingue mayúsculas y acentos, y `[ab]` busca solo palabras enteras.
- La lista de la izquierda tiene los scripts del proyecto (el clic derecho ofrece lo mismo que en *Archivos*) y lo que hay dentro del abierto.

| Teclas | |
|---|---|
| `Ctrl+F`, `Ctrl+H`, `F3` / `Shift+F3` | Buscar, reemplazar, siguiente / anterior |
| `Ctrl+/` | Comentar |
| `Ctrl+D`, `Ctrl+Shift+K`, `Ctrl+L` | Duplicar, borrar, elegir la línea |
| `Alt+↑/↓`, `Shift+Alt+↑/↓` | Mover, duplicar las líneas |
| `Ctrl+Enter`, `Ctrl+Shift+Enter` | Línea nueva debajo, encima |
| `Ctrl+]`, `Ctrl+[` | Más o menos sangría |
| `Alt+clic`, `Ctrl+Alt+↑/↓` | Un cursor más |
| `Ctrl+Shift+D` | Elegir la palabra, y luego un cursor más en la siguiente que sea igual |
| `F12`, `Ctrl+clic` | Ir a donde se declara |
| `Shift+F12` | Ver quién lo usa |
| `F2` | Cambiar el nombre en todos los sitios |
| `Ctrl+C`, `Ctrl+X` sin nada elegido | Copiar, cortar la línea |
| `Ctrl+↑/↓` | Mover la vista sin mover el cursor |
| `Ctrl+Tab`, `Ctrl+W` | Otro script, cerrar |
| `Ctrl+rueda` | Tamaño de la letra |
| `F9` | Punto de parada ([DEBUGGER.md](DEBUGGER.md)) |

## Jugar y la consola

- `F5` juega desde la primera escena, `F6` solo la abierta, `F8` para. Con el juego en marcha, `F5` y `F6` lo empiezan de nuevo. La flecha
  junto a los botones tiene todas las escenas.
- Antes se guarda todo. El juego es otro proceso (`nuvia run`), así que si falla, el editor sigue.
- **Salida**: lo que dice el juego, y cómo acabó. Un clic en una línea con `archivo.ks:12` o `escena.nscn:3` lleva allí. Se puede filtrar, ver
  solo los avisos o los errores, y copiar lo que se ve. Sigue el final mientras esté a la vista; si se sube a leer, se queda donde está.
- **Problemas**: los del script y la escena abiertos. **Eventos**: lo que se ha ido haciendo.
- **En vivo**: los nodos del juego en marcha y dónde está cada uno, que se puede cambiar sin pararlo. **Depurar**: ver [DEBUGGER.md](DEBUGGER.md).

## Buscar

| Teclas | |
|---|---|
| `Ctrl+P` | Archivos, nodos y órdenes, aunque falten letras: `plks` encuentra `player.ks`. Sin escribir nada, lo último que se abrió |
| `Ctrl+Shift+P` | Órdenes: guardar, exportar, tamaño de la interfaz... |
| `Ctrl+Shift+F` | Un texto en todos los archivos, con lo que aún no se ha guardado. Si hay algo elegido en el código, eso |

En el mismo cuadro, `>` busca órdenes, `@` nodos, `#` textos y `:12` va a esa línea. Un texto encontrado lleva a su sitio: en un script, a la
línea; en una escena, al nodo; en un idioma, a la fila de la tabla. Aquí y en los demás buscadores del editor dan igual las mayúsculas y los
acentos (`camara` encuentra `Cámara`), y sirven las flechas, `RePág`, `AvPág` y `Enter`.

## Los ajustes del proyecto

*Proyecto > Ajustes del proyecto...* enseña `project.nuvia` por secciones: juego, pantalla, física, entrada, idiomas, globales, Konsole y
exportación. El cuadro de arriba busca en todas. En *Entrada*, *Añadir tecla* espera a que se pulse una tecla, un botón del ratón o uno del
mando. Nada se escribe hasta pulsar **Aplicar**, que antes comprueba que todo esté bien y dice lo que no. Lo que el editor no conoce de ese
archivo se queda como estaba.

## Idiomas

La pestaña **Idiomas** edita los textos del juego: ver [I18N.md](I18N.md).

El propio editor está en inglés, español, portugués, francés, alemán, ruso, japonés, chino simplificado, chino tradicional y coreano. Sus textos
están en `src/editor/lang/editor.nlf`; los del ruso, el japonés, el chino y el coreano son traducción automática sin revisar por hablantes.

Las letras que no tiene su fuente (IBM Plex Sans) las toma de las del sistema: con lo que trae Windows o macOS se ve cualquier alfabeto. En un
Linux sin letras de japonés, chino o coreano se instalan las del sistema, o se bajan solo para el editor (Noto Sans CJK, de 10 a 18 MB, licencia
OFL): `nuvia fonts install ja|zh|tc|ko|all`.

## Para quien toca el código del editor

- `src/editor`, interfaz con `vendor:microui` dibujada con SDL2. El motor no sabe que existe.
- Lo que hay en el inspector y en los ajustes son **tablas** (`INSPECTOR` en `inspector.odin`, `SETTINGS` en `settings.odin`): una fila más es
  un campo más. Los menús están en `popups.odin` y `menus.odin`.
- Deshacer (`history.odin`) guarda, por cada paso, solo las líneas que cambiaron (`engine/textdiff.odin`): 500 pasos casi no ocupan. La escena
  y la tabla de textos tienen cada una su historia, y en la pestaña Idiomas se deshace lo último de cualquiera de las dos.
- El código: `code_text.odin` es el texto y sus cursores (todo cambio pasa por `change()`, que apunta cómo deshacerlo y se lleva consigo los
  otros cursores, los avisos y los puntos de parada), `code_names.odin` sabe qué es cada nombre (sin listas propias: pregunta al motor y a los
  scripts), y de ahí salen los colores, lo que se ofrece (`code_complete.odin`), las fichas y `F12`.
- `code_rename.odin` cambia un nombre en todos los sitios. Qué es cada uno y dónde se declara se lo dice el propio lenguaje (`ks.names_said`); de
  quién es lo que va detrás de un punto lo busca en los nodos que tienen ese script en las escenas.
- Los archivos: `files.odin` los renombra, mueve y borra, `uses.odin` sabe quién nombra a cada uno, `bring.odin` trae los que se sueltan y
  `preview.odin` tiene las imágenes en pequeño, que lee otro hilo, y los sonidos de la lista.
- Cada letra se dibuja la primera vez que hace falta (`letters.odin`). Las listas largas solo dibujan lo que se ve (`Long_List` en `ui.odin`).
- En reposo no dibuja: duerme hasta que pasa algo, y gasta cerca del 0 % del procesador.
- Los colores están escritos para el tema oscuro (`C_BG`, `C_TEXT`...) y `paint(c)`, al dibujar, los pasa al que se haya elegido (`look.odin`). Un
  alto o un ancho que depende de la letra se pide con `tall(24)` y `wide(120)`; un ajuste nuevo del editor es una fila de `PREFS` (`prefs.odin`).
- Lo que no está guardado va a `<proyecto>/.nuvia/unsaved-<proceso>.txt`, y lo que había abierto a `.nuvia/left.txt` (`keep.odin`).
- Exportar es otro proceso (`play.odin`). Para Google Play, `shop.odin` pide la clave y su contraseña, que solo pasa por el entorno de ese proceso: nunca se guarda ni va
  en una orden.
- Todo texto que se ve pasa por `T("...")` y está en `editor.nlf`. `tests/editor_texts_test.odin` falla si falta en algún idioma.

### Las pruebas

```powershell
.\build.ps1 -TestEditor
```

Cada archivo de `tests/editor` es una lista de pasos, y una **mano** los hace como una persona, con el ratón y el teclado, en una copia de un
ejemplo y con la ventana oculta:

```
# examples/scenes: qué se prueba
click tree:Hint
click "Position+130,0"
text 64 * 2
key Return
expect scene position = Vec2(128, 14)
```

Los pasos están explicados en `src/editor/hand.odin`. Para verlos en pantalla: `NUVIA_EDITOR_HAND=<archivo>` y `nuvia edit <copia del proyecto>`.
Un editor abierto con alguna variable `NUVIA_EDITOR_...` no lee ni cambia las preferencias ni la lista de proyectos de quien lo usa, ni su
portapapeles, ni manda nada a su papelera. `NUVIA_EDITOR_USER=<carpeta>` le da unas preferencias propias.
