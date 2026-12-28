# KScript

El lenguaje de scripting de Nuvia. Se escribe como Python; se organiza en nodos, escenas y señales. Un archivo `.ks` es una clase.

```gdscript
extends Node2D            # el tipo de nodo al que se pone (opcional)

signal hit(damage)        # señal
const MAX_HP: int = 100
var hp: int = MAX_HP      # con tipo (opcional): se comprueba al asignar
var pos := Vec2(1, 2)

func take(d: int = 1) -> int:
    hp -= d
    hit.emit(d)
    return hp
```

## Variables y tipos

`int` (64 bits), `float`, `bool`, `String`, `Vec2`, `Vec3`, `Array`, `Dict` (claves `String`), `Callable` (una función), `Signal`, `null` y los nodos.

- `var x` admite cualquier cosa; `var x: float` solo eso (un `int` pasa a `float` solo; lo demás es un error). Sin valor, empieza en el cero de su tipo: `0`, `""`, `[]`...
- `const X = 1` no cambia. Los tipos valen también para los parámetros y para lo que devuelve una función: `func f(a: int, b = 2) -> bool:`.
- Una variable declarada dentro de un bloque (`if`, `for`...) solo existe en él, y puede llamarse como otra de fuera. Dos veces en el mismo bloque es un error.
- Números: `1_000`, `0xFF`, `0b1010`, `.5`, `2e-3`. Textos: `"..."` o `'...'`, con `\n \t \" \\ \u00e1`.
- `true` y `false` no son números: `true + 1` es un error, y una propiedad que pide un número no los acepta (para convertirlos, `int(x)` o `float(x)`).
- Al enseñarlo (`print`, `str`), un número se escribe entero y sin colas: `1000000` y no `1e+06`, `0.1` y no `0.10000000149`. Para fijar los decimales, `"%.2f" % x`.
- Una línea larga sigue en la siguiente dentro de `( )`, `[ ]`, `{ }`, o acabándola en `\`.

## Operadores

| | |
|---|---|
| `+ - * / % **` | `int / int` es una división entera (`7 / 2` = 3): escribe `7.0 / 2` o `float(a) / b`. `%` da siempre un resultado con el signo del divisor (`-1 % 4` = 3). Dividir por cero es un error |
| `== != < <= > >=` | se encadenan: `0 <= x < ancho`. Dos listas o diccionarios son iguales si lo que contienen lo es |
| `and or not` | |
| `in`, `not in` | `3 in lista`, `"clave" in diccionario`, `"la" in "hola"` |
| `a if c else b` | |
| `"..." % valor` | `"%d %s %.2f" % [a, b, c]`: `%d` entero, `%f` decimales, `%s` cualquier cosa, `%x` hexadecimal, `%%` el signo. `%5d` reserva 5 caracteres, `%-5s` rellena por la derecha, `%02d` con ceros |

Los vectores se suman y restan entre sí, y se multiplican y dividen por un número o por otro vector. `texto + texto` los une (`str()` convierte lo demás); `texto * 3` lo repite; `lista + lista` da una lista nueva.

## Control de flujo

```gdscript
if hp <= 0:
    die()
elif hp < 20:
    warn()

for i in range(3):          # 0, 1, 2 — también range(desde, hasta) y range(desde, hasta, paso)
    print(i)
for enemy in enemies:       # una lista; con un diccionario, sus claves; con un texto, sus caracteres
    enemy.hp -= 1
while t < 1.0:
    t += 0.1

match state:
    "idle", "wait":         # varios valores para el mismo bloque
        play("idle")
    "run":
        play("run")
    _:                      # cualquier otro
        pass
```

Además: `break`, `continue`, `pass`, `return`.

## Listas, diccionarios, textos y vectores

`lista[0]` es el primero y `lista[-1]` el último; fuera de rango es un error. `dict["clave"]` o `dict.clave`; si puede faltar, `dict.get("clave", otro)`. Los textos se cuentan en caracteres, no en bytes (`len("niño")` = 4), y no se cambian letra a letra: se hace uno nuevo.

| | Métodos |
|---|---|
| `Array` | `size() is_empty() clear() append(v...) insert(i, v) remove_at(i) erase(v) pop_back() pop_front() front() back() has(v) find(v, desde) count(v) slice(desde, hasta) duplicate() reverse() shuffle() pick_random() sort() sort_by(propiedad o función) sum() join(separador)` |
| `Dict` | `size() is_empty() clear() has(k) get(k, otro) erase(k) keys() values() duplicate()` |
| `String` | `length() is_empty() to_upper() to_lower() strip() begins_with(t) ends_with(t) contains(t) find(t, desde) replace(a, b) split(separador) substr(desde, cuántos) to_int() to_float()` |
| `Vec2`, `Vec3` | `length() length_squared() normalized() limit(máximo) dot(v) cross(v) distance_to(v) lerp(v, t) abs()`; `Vec2` además `angle()` y `rotated(grados)` |

```gdscript
enemies.sort_by("hp")                 # por una propiedad de cada uno
enemies.sort_by(self.distance)        # o por lo que dé una función

func distance(e):
    return position.distance_to(e.position)
```

Las listas y los diccionarios se comparten: `var b = a` es la misma lista; `a.duplicate()`, una copia. Los vectores, los números y los textos se copian solos.

## Funciones incluidas

- Conversión: `str int float bool typeof len`. `int("x")` y `float("x")` dan `null` si el texto no es un número.
- Números: `abs sign min max clamp floor ceil round sqrt pow exp log sin cos tan asin acos atan atan2 deg_to_rad rad_to_deg`. `min` y `max` admiten varios valores o una lista.
- Movimiento: `lerp(a, b, t)` (números, vectores y colores), `toward(x, meta, paso)` (se acerca sin pasarse), `snap(x, paso)` (el múltiplo más cercano), `wrap(x, desde, hasta)` (da la vuelta), `remap(x, desde1, hasta1, desde2, hasta2)`.
- Azar: `randf()`, `randi()`, `randf_range(a, b)`, `randi_range(a, b)` (los dos incluidos), `seed(n)` para que salgan siempre los mismos.
- Otras: `print range Vec2 Vec3 Color push_error assert(condición, mensaje)`. Constantes: `PI TAU INF`.

Los ángulos de los nodos, `Vec2.angle()` y `rotated()` van en **grados**; `sin`, `cos`, `tan` y sus inversas, en radianes (`cos(deg_to_rad(rotation))`).

## Señales

```gdscript
signal died(reason)

func _ready():
    died.connect(self.on_died)        # sin paréntesis: la función, no su resultado
    died.emit("fell")

func on_died(reason):                 # puede dejarse los últimos argumentos que no use
    print(reason)
```

`disconnect(f)` e `is_connected(f)`. Conectar dos veces la misma función es como una. Si una de las que escuchan falla, las demás siguen. Un nodo que deja de existir deja de escuchar.

## Anotaciones y atajo de ruta (`@ready`, `@export`, `$`)

- `$Hijo` equivale a `get_node("Hijo")`; `$Pivot/Caja` baja más; `$"Mi nodo"` (con comillas) admite espacios; `$../Hermano` sube. (`$A/b` se lee como ruta; para dividir un nodo por algo escribe `$A / b` con espacios o usa `get_node`.)
- `@ready var caja = $Pivot/Caja`: el inicializador se evalúa **cuando el nodo y sus hijos existen**, justo antes de `_ready` (para las variables normales corre al adjuntar el script, cuando los hijos aún no están). Se puede combinar con tipo: `@ready var etiqueta: Label = $Titulo`.
- `@export var velocidad: float = 40.0`: la variable aparece en el inspector (sección *Variables del script*), cada nodo puede fijar su valor y se guarda en la escena como una línea más (`velocidad = 90.0`). El valor del `.nscn` sustituye al del script antes de `_ready`; el tipo declarado se comprueba al asignar.
- Cualquier otra `@nombre` es un error (`unknown annotation`). Ejemplo: `examples/exports`. En el editor, arrastra un nodo del árbol al script: suelta = `$Ruta` en el cursor; con **Ctrl** también declara `@ready var nombre = $Ruta`; con **Ctrl+Mayús** declara `@export var nombre_path: String = "Ruta"`.

## Ciclo de vida

`_ready()` al entrar en el juego (los hijos antes que su padre), `_process(delta)` en cada fotograma, `_physics_process(delta)` 60 veces por
segundo y `_exit_tree()` al salir. Lo que mueve la física se dirige en `_physics_process`; en `_process` está donde se ve, que en una
pantalla de más de 60 Hz es a medio camino entre dos pasos (docs/PHYSICS.md). Se llaman en el orden del árbol. El nodo que entra durante un fotograma empieza a recibirlos en el
siguiente, y el que sale ya no los recibe.

## Nodos

`self` es el nodo del script; sus propiedades y métodos se usan sin nada delante (`position`, `get_node("X")`).
Todos tienen `name, parent, visible, while_paused, locked, scene` y `get_node(ruta) get_parent() get_children() get_child_count() add_child(n) remove_child(n) queue_free() is_inside_tree()`;
los que están en un sitio, además, `position, global_position, rotation, scale` y `translate(v) rotate(grados) look_at(punto)`. Lo de cada tipo está en su documento
(PHYSICS.md, 3D.md, TILEMAP.md, INPUT.md, ANIMATION.md...), y en el editor basta con dejar el ratón encima de un nombre para ver qué hace, con un ejemplo.

Lo que no vale se dice con su línea y no cambia nada: `position = 3` da *'position' of Node2D must be a Vec2, got 3*, y un nombre mal escrito, el más parecido
(*did you mean 'position'?*).

Crear: `var n = ColorRect.new()`. Escenas: `Game.instantiate("enemy.nscn")`, `Game.change_scene("level2.nscn")`; ver SCENES.md.

**Un nodo liberado cuenta como `null`** para quien lo guardara: `if target:` basta para saber si sigue ahí, y `target == null` es cierto. Usarlo (leer una propiedad, llamar a un método) es un error que dice qué nodo era.

### Label (texto)
`text`, `font` (ruta a `.ttf` del proyecto; vacío = fuente integrada), `font_size` (px), `align` (`"left"|"center"|"right"`), `color`, `size` (ancho de caja para alinear; 0 = ajustar al texto), `text_size` (solo lectura).
Las letras integradas son finas y sencillas, y tienen los signos de los idiomas de Europa con alfabeto latino; para un juego de verdad incluye un `.ttf` (ver FONTS.md).

## Globales

`Input` (`is_action_pressed/just_pressed/just_released`, `is_key_pressed("A")`, `get_axis`, `get_vector`, `mouse_position`, `is_mouse_button_pressed`, táctil: `touch_count`, `is_touch_down(i)`, `is_touch_just_pressed(i)`, `is_touch_just_released(i)`, `get_touch_position(i)`; nodos `Joystick`/`TouchButton`, ver INPUT.md), `Flux` (líneas de tiempo de animación, ver FLUX.md), `Save` (guardar partidas, ver SAVE.md), `Game` (`quit()`, `paused` (ver SAVE.md), `time`, `fps`, `screen_size`, `root`, `gc_collect()`, `gc_objects`, `gc_collections`). La memoria de arrays, dicts, strings y demás valores la gestiona un recolector automático (ver GC.md); no hay que liberar nada a mano.
Acciones por defecto: `ui_left/right/up/down` (flechas + WASD), `ui_accept`, `ui_cancel` (Esc / botón Atrás de Android), `click` (ratón o primer dedo; `just_pressed/just_released` solo en el fotograma del cambio).

`Nuvia` tiene datos de solo lectura del motor y del juego en marcha: `Nuvia.version`, `Nuvia.platform` ("windows" | "linux" | "macos" | "android" | "other"), `Nuvia.project_name`, `Nuvia.fps`, `Nuvia.is_editor`. El nombre es corto y propio del motor para no reservar palabras comunes como `Globals` o `Config`. Las globales del proyecto se declaran con autoloads (Ajustes del proyecto), con el nombre que elija cada desarrollador.

## Errores

**Antes de ejecutar** (`nuvia check`, el editor y la exportación los enseñan con `archivo:línea`): los de sintaxis, y también nombres declarados dos veces, constantes que cambian, funciones del script llamadas con argumentos de más o de menos, `break` fuera de un bucle, parámetros con valor por defecto antes de otros sin él, y variables usadas antes de tener valor. Un script con uno de estos no carga.

**En marcha**: la función donde ocurre termina, el error se escribe con su línea y con quién la llamó, y el juego sigue. El mismo error repetido cada fotograma se escribe una vez, y otra al llegar a 100, 1 000...

**Límites**, para que un script nunca cuelgue el juego: 20 millones de pasos (vueltas de bucle y llamadas) y unos 128 MB de listas y textos por llamada del motor, y 1 000 llamadas unas dentro de otras (menos en Android, donde la pila es más pequeña). Al pasarse, esa llamada termina con un error.

## Rendimiento

Las variables se resuelven al cargar el script, no al ejecutarlo. En un portátil de 2017 (Intel i7-7700HQ), por cada operación: una suma en un bucle, 25–45 ns; una llamada a una función del script, unos 100 ns; leer `position`, 40 ns; `str(i) + "a"`, 500 ns. Para medirlo: `.\build.ps1 -Bench` (`tests/bench`).
