# Konsole

La consola de desarrollo de un juego Nuvia en ejecución. Texto de comandos sobre el juego, con historial (↑/↓), Tab completa, Ctrl+V pega, Ctrl+L limpia, RePág/AvPág y rueda desplazan, Esc cierra.

## Cuándo existe (seguridad)

La decisión se toma **una vez, al arrancar**, con dos datos: si el juego corre desde un pack exportado y el valor `konsole` de su `project.nuvia`. Ninguna tecla, argumento ni variable de entorno la cambia.

| Dónde corre | `konsole` | Resultado |
|---|---|---|
| `nuvia run`, Jugar del editor | (nada) / `on` | **Debug**: todos los comandos del motor. Tecla `` ` `` o F12 (en móvil: no hay tecla; usa `Konsole.open()`) |
| `nuvia run` | `off` | apagada |
| Exportación normal (release) | cualquiera | el exportador escribe `konsole = off` en el pack → **apagada** (o `on` si el proyecto dice `konsole = on`) |
| Exportación `--debug` | cualquiera | el exportador escribe `konsole = debug` → Debug |
| Release con `konsole = on` | | **Limitada**: solo los comandos que registre el juego + `help`, `clear`, `close`. Se abre con su propia combinación (`konsole_key`, por defecto `ctrl+shift+f10`) y, si hay `konsole_pass`, pide contraseña (3 fallos = bloqueada hasta reiniciar) |

Con la consola apagada, `Konsole.*` existe y **todas sus llamadas no hacen nada** (los scripts no fallan al exportar). Una exportación `--debug` no debe publicarse. La contraseña se guarda como hash SHA-256 con sal (`konsole_pass`); Ajustes del proyecto ▸ Konsole la escribe por ti.

```
nuvia export windows MiJuego              # release: Konsole apagada
nuvia export windows MiJuego --debug      # pruebas: Konsole completa
```

## Comandos (Debug)

`help`, `clear`, `fps`, `lang [código]`, `tree [ruta]`, `get <nodo> <prop>`, `set <nodo> <prop> <expresión>`, `eval <expresión>`, `scene <archivo.nscn>`, `pause`, `resume`, `quit`, `close`. `<nodo>` es una ruta (`Main/Player`) o un nombre suelto: se busca en todo el árbol. `get`/`set` leen y escriben propiedades del nodo y variables de su script; `eval` ejecuta una expresión KScript. `lang xx` activa el pseudo-idioma. Los comandos del motor que modifican el juego solo existen en Debug.

## Singleton `Konsole` en KScript

```
Konsole.register("give", give, "añade monedas")   # func give(args): args = Array de String
Konsole.print("hola", 3)                          # escribe en la consola
Konsole.run("tree")                               # como teclearlo (con los permisos del modo)
Konsole.open()   Konsole.close()   Konsole.toggle()
Konsole.enabled   Konsole.debug   Konsole.is_open
```

Los `print` de los scripts también salen en la consola en Debug. Mientras está abierta el juego no recibe teclado ni puntero. Ejemplo: `examples/konsole`.

## Edición en vivo desde el editor

Al jugar desde el editor (F5/F6), la pestaña **En vivo** de la consola del editor muestra el árbol de nodos del juego que corre. Elige un nodo y cambia su posición con los campos: el juego la cambia al instante (es el comando `set`, nada se guarda en la escena). El botón "Recargar scripts" equivale al comando `reload`.

El canal son dos archivos en `<proyecto>/.nuvia/` (`live_tree`: juego → editor, `live_cmd`: editor → juego). Solo existe en Debug y con el juego lanzado por el editor; un release no lo lee nunca.

## Recarga de scripts en caliente

Mientras desarrollas (juego sin pack, Debug), si guardas un `.ks` el juego lo recompila y lo aplica a las instancias vivas: **las variables conservan su valor**, las variables y señales nuevas se inicializan, y las funciones nuevas se usan en la siguiente llamada. Si el script nuevo tiene un error se muestra y sigue el viejo. También con el comando `reload`. Límite: las funciones ya guardadas en un Callable (señales conectadas, tweens) siguen con el código viejo hasta volver a conectarlas; los cambios de `extends` no se aplican.

Verificado en Windows: edición de posición y recarga con un juego real lanzado con `--control`; la pestaña del editor se vio en captura con un árbol de prueba, sin pulsar sus campos a mano.
