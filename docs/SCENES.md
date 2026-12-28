# Escenas (`.nscn`)

Una escena es un archivo de texto con nodos, unos dentro de otros. La escribe el editor, y también se puede escribir a mano.

```
[Node2D] Jardin
    script = "jardin.ks"
    velocidad = 3.5
    [Sprite2D] Casa
        texture = "casa.png"
        position = Vec2(100, 80)
        [Label] Cartel
            text = "Hola"
```

- `[Tipo] Nombre` es un nodo. Cuatro espacios más a la derecha = dentro del que tiene encima. El primero es la **raíz**, y solo hay una.
- `propiedad = valor` va debajo de su nodo. El valor es una expresión de KScript: `12.5`, `"texto"`, `Vec2(3, 4)`, `Color(1, 0, 0)`,
  `[1, 2, 3]`, `64 * 3`. Lo que no se dice tiene su valor de fábrica.
- `script = "archivo.ks"` le da su script, y las variables `@export` de ese script se escriben igual que las propiedades (`velocidad`).
- Una línea que empieza por `#` es un comentario. El editor no los conserva al guardar.

## Una escena dentro de otra

En vez de un tipo de nodo se escribe el archivo de otra escena, y todo lo que tiene aparece ahí:

```
[Node2D] Nivel
    [enemigos/slime.nscn] Slime1
        position = Vec2(300, 80)
        velocidad = 9
        $Cuerpo.color = "#ff0000"
        [Label] Cartel
        [Sprite2D] Cuerpo/Cabeza/Gorro
            texture = "gorro.png"
    [enemigos/slime.nscn] Slime2
        position = Vec2(500, 80)
```

- Lo que se cambia en `slime.nscn` cambia en todos los sitios donde se usa. Solo se queda como está lo que aquí se dice distinto.
- `propiedad = valor` cambia la raíz de esa copia. Para cambiar un nodo de dentro se escribe su ruta: `$Cuerpo.color`,
  `$Cuerpo/Cabeza.visible`, o entre comillas si tiene espacios: `$"Gorro grande".color`. Si hay varios hermanos con el mismo nombre,
  `Ojo#2` es el segundo.
- `[Label] Cartel` añade un nodo más, y `[Sprite2D] Cuerpo/Cabeza/Gorro` lo añade dentro de uno de los que trae la escena.
- La primera línea también puede ser otra escena: así se hace una **variante**. En `examples/scenes`, `rose.nscn` es una `flower.nscn`
  más alta y de otro color.
- Los nodos que trae una escena no se pueden quitar, renombrar ni reordenar desde fuera. Se ocultan con `visible = false`, o se separa
  la copia de su escena (ver más abajo).
- Una escena no puede estar dentro de sí misma, ni directamente ni por medio de otra. Se avisa con el camino que lo provoca.

## Desde un script

```
var enemigo = Game.instantiate("enemigos/slime.nscn")   # la raíz, todavía fuera del juego
enemigo.position = Vec2(200, 100)
enemigo.get_node("Cuerpo").color = "#00ff00"
add_child(enemigo)                                      # ahora entra, y se llama a su _ready

Game.change_scene("nivel2.nscn")                        # al terminar el fotograma
print(enemigo.scene)                                    # "enemigos/slime.nscn"
```

El archivo se lee una sola vez, así que crear muchas copias cuesta poco. Mientras se desarrolla, si cambia se vuelve a leer.

Esa primera vez sí se puede notar: leer un enemigo nuevo con sus dibujos y sus sonidos cuesta unas milésimas, y en mitad de la partida eso es un tirón.
`Game.preload` lo lee antes, cuando da igual esperar un poco (el `_ready` del nivel, por ejemplo):

```
func _ready():
    Game.preload("enemigos/jefe.nscn")             # la escena, sus scripts, sus dibujos y las escenas que tiene dentro
    Game.preload(["sonidos", "enemigos"])          # o carpetas enteras
```

No crea nada ni ejecuta nada. Vale para escenas, scripts, imágenes, sonidos, modelos y fuentes; lo que ya estaba leído no se lee otra vez. Las escenas que
solo se nombran (`siguiente = "nivel2.nscn"`) no se leen: son otro sitio.

## Lo que se queda fijo en la pantalla

La `Camera2D` mueve el mundo entero. Para que algo no se mueva con ella, un marcador o una barra de vida, se le pone `overlay = true`:

```
[Node2D] Hud
    overlay = true
    [Label] Puntos
        position = Vec2(16, 16)
```

Vale para él y para todo lo que tiene dentro. Su posición se mide desde la esquina de la pantalla, esté dentro de lo que esté, y se
dibuja encima del mundo, con `z_index` para ordenar unos y otros. Los controles (`TouchButton`, `Joystick`, `Menu`) son así siempre
(docs/INPUT.md). Sin una `Camera2D`, como en un juego en 3D, todo lo 2D está quieto y no hace falta.

## Lo que no se pierde al cambiar de escena

`autoload.Score = score.ks` en `project.nuvia`, o *Ajustes del proyecto ▸ Globales*, crea ese script (o esa `.nscn`) al arrancar y lo deja
vivo aunque se cambie de escena. Cualquier script lo usa por su nombre: `Score.points += 1`, `Score.add(5)`. Se crean en el orden en que
están escritos. El nombre lo elige cada uno, con letras, dígitos y `_`, y no puede ser uno de Nuvia (`Input`, `Game`, `Sprite2D`...).
Ejemplo: `examples/globals`.

## En el editor

- **Ponerla**: arrastra un `.nscn` desde Archivos a la vista o al árbol, o clic derecho > *Añadir a la escena abierta*.
- En el árbol sale en azul, y lo que trae dentro, más apagado y plegado. En el inspector, *Escena* dice cuál es: se puede **abrir** (como
  con el botón azul de su fila) o **separar**, y entonces sus nodos pasan a ser de esta.
- Una flecha junto a una propiedad dice que aquí se cambió: al pulsarla vuelve a ser como en su escena.
- Clic derecho en un nodo > *Guardar como escena...* convierte esa rama en un archivo y la deja aquí como copia suya.
- Clic derecho en un `.nscn` > *Nueva escena basada en esta...* crea una variante.
- Si una escena que está dentro de la abierta cambia, aquí o en otro programa, se ve al momento.

## Si algo está mal

`nuvia check` y la consola dicen el archivo y la línea:

```
nivel.nscn:7: 'Slime1' has nothing at 'Cuerp' (did you mean 'Cuerpo'?)
```

Si lo que no se entiende es una propiedad, un script o una imagen, el resto de la escena sigue sin ello, y el editor guarda esa línea para
no perderla: se ve al final del inspector, en *Sin entender*. Si lo que falla es la forma del archivo, la escena no se abre.
Los límites son 32 escenas unas dentro de otras y 100 000 nodos.

Una escena escrita o guardada con otro programa se lee igual en UTF-8, en UTF-16 o con las letras de Windows.
