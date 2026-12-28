# Guardar partidas y pausar

Ejemplo de las dos cosas: `examples/sparks`, un juego corto completo (menú, nivel, pausa, partida guardada y final).

## `Save`: lo que el juego recuerda

```
Save.set("best", 62.5)                     # guarda un valor con un nombre
var best = Save.get("best", 0.0)           # lo lee; si no está, devuelve el segundo valor
Save.set("game", {"lamp": "Lamp2", "hearts": 3, "got": ["Spark1", "Spark2"]})
```

| | |
|---|---|
| `Save.set(clave, valor)` | Guarda: números, textos, `true`/`false`, `null`, `Vec2`, `Vec3`, y listas y diccionarios con cualquiera de ellos. |
| `Save.get(clave, por_defecto)` | Lee. Un `int` vuelve como `int` y un `float` como `float`. |
| `Save.has(clave)` · `Save.keys()` | ¿Está? · Lista de claves. |
| `Save.erase(clave)` · `Save.clear()` | Olvida una · olvida todo. |
| `Save.write()` | Escribe en disco ahora mismo. No hace falta llamarlo. |
| `Save.path` | El archivo, para enseñarlo o copiarlo. |

- **Se escribe solo**: como mucho medio segundo después de un cambio, al pasar a segundo plano en el móvil y al cerrar.
- **Una copia, no un enlace**: si después cambias la lista que guardaste, lo guardado sigue igual hasta el siguiente `set`.
- **Nodos, funciones y señales no se guardan**: es un error que dice la clave. Guarda su nombre o su posición.
- Hay un archivo por juego, según el `name` de `project.nuvia`; si cambias el nombre, empieza vacío. Está en la carpeta que cada sistema reserva para
  esto (en Windows, `%APPDATA%\Nuvia\<nombre>\game.save`; en Android, la carpeta privada de la app).
- Se escribe primero en otro archivo y luego se cambia por el bueno: un apagón a medias no estropea la partida anterior.
- Es texto y no va cifrado: quien quiera puede abrirlo y cambiarlo. Al leerlo **nunca se ejecuta nada**, venga de donde venga.
- Si está dañado, se lee lo que se pueda y el original se guarda al lado como `game.save.bad`.
- Para probar con otra carpeta: variable de entorno `NUVIA_SAVE_DIR`.

## `Game.paused`

```
Game.paused = true
```
Se paran los scripts (`_process` y `_physics_process`), la física, las animaciones, los `Flux` y `Game.time`. La música sigue.

Lo que deba seguir vivo, como el menú de pausa, lleva `while_paused = true` (en el Inspector, *En pausa*); vale también para todo lo que tiene
dentro. Los botones y los menús funcionan siempre, así que a una pausa hecha con un `Menu` no le hace falta (docs/INPUT.md, `examples/menus`).
Cambiar de escena quita la pausa.

## Estado
Probado en Windows con una partida entera de `examples/sparks` jugada de principio a fin con toques simulados. En un Galaxy S25 Ultra: la partida sigue ahí después de cerrar la app a la fuerza. En Linux (Ubuntu en WSL2): partida entera, se guarda en `~/.local/share/Nuvia/<nombre>/`. macOS: sin verificar.
