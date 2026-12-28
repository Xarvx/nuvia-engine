# Recolector de basura (GC) de KScript

Mark & sweep preciso sobre todo lo que un script puede crear en el heap: `Array`, `Dict`, `Callable`, `Signal`, instancias de script y los **strings generados en ejecución** (`+`, `str()`, `join`, `split`, `%`, `to_upper`... ). Código: `src/kscript/gc.odin`.

## Cuándo se ejecuta

Sólo en un **punto seguro**: al final de cada fotograma (`engine.step` llama a `ks.gc_step`), cuando no hay ningún marco de script activo. Se dispara cuando la presión de asignación desde la última recogida (`gc.since`) supera lo que quedó vivo tras la última (y al menos 6 MB). Se cuenta en unidades de 32 bytes, lo que cada cosa pide de verdad al sistema: una lista de un millón de números pesa más que cien vacías, un diccionario con una sola cosa dentro ya son 900 bytes, y un nodo, lo suyo (`gc_grew`, cuando crece después de nacer: las esquinas de un modelo animado, los bloques de un `TileMap`). Un script no puede recolectar a mitad de una llamada: `Game.gc_collect()` sólo *solicita* una recogida, entera, que se hace al final del fotograma.

Una recogida son dos cosas. **Marcar** lo que se puede alcanzar se hace de una vez, porque mientras tanto nada puede cambiar. **Liberar** lo demás, que es lo que más
tarda, se reparte en los fotogramas siguientes (`SWEEP_FRAMES`, unos 20): miles de `free` seguidos se ven como un tirón. Nadie puede llegar ya a lo que espera a ser
liberado, y lo que se crea mientras tanto nace marcado. Si hace falta otra recogida antes de que acabe, primero se termina la que había. `ks.gc_collect` lo hace todo de
golpe (las pruebas, el editor, `Game.gc_collect()`).

Como nada se recoge hasta que la llamada termina, hay un tope de lo que una sola puede dejar atrás (`MAX_GARBAGE`, unos 256 MB): al pasarlo, la llamada acaba con un error. A las que vienen detrás en el mismo fotograma les queda siempre un poco: no pagan lo de otra. Y si entre todas pasan de 256 MB en un mismo fotograma, los `_process` que falten esperan al siguiente (`scripts_run`, en `engine.odin`). Si lo que los scripts guardan pasa de 256 MB se avisa una vez, porque casi siempre es una lista que solo crece.

`Game.gc_objects` (objetos rastreados vivos) y `Game.gc_collections` (nº de recogidas) sirven para depurar.

## Raíces

- Las globales del intérprete.
- `Interp.gc_roots` (el motor marca ahí el árbol de nodos y los `Flux` en marcha).
- Los nodos no son del GC (siguen siendo *tombstones*): se recorren mediante `Native_VTable.trace` (hijos y señales) y su `instance` (script adjunto).
- El marcado no es recursivo: lo que se alcanza se apunta en una lista (`gc.found`) y se mira después, así que una cadena de un millón de objetos no gasta pila.
- Una instancia de script vive mientras viva su nodo (o alguien la referencie), y **mantiene vivo a su nodo**: una función conectada a la señal de otro nodo nunca apunta a memoria liberada. Al liberar un nodo (`queue_free`) el motor pone `native.instance = nil` y el GC reclama la instancia en la siguiente recogida; el nodo queda marcado (`native.dead`) y para los scripts cuenta como `null`.

## Nodos y Flux (objetos del motor)

Nodos y `Flux` se registran con `ks.gc_track_native(&n.native, finalizador, bytes)` (`node_new`, `flux_new`). Tras marcar, todo objeto registrado que nadie alcanza se finaliza (`node_finalize`, `flux_finalize`: liberan solo su propia memoria, nunca tocan otros objetos rastreados).

- Un nodo es alcanzable si está en el árbol (raíz), o si un script, un Flux o una zona lo referencia. `node_trace` marca hijos, **padre** (quien guarda un hijo mantiene vivos a sus ancestros, así `get_parent()` nunca apunta a memoria liberada), `prev_overlaps` y las señales.
- Un nodo `queue_free`d (tombstone) o creado con `Tipo.new()` y nunca añadido al árbol se reclama en cuanto ningún script lo guarda. Un Flux mantiene vivos los nodos que mueve, también cuando ha acabado: se le puede dar a `play()` otra vez.
- Las señales del motor (`body_entered`, `animation_finished`, `finished`) son `ks.new_signal` rastreadas, como las de los scripts.
- `node_init_defaults` se usa también sobre nodos que no son del juego (los de comparar al guardar, la cámara del editor): el registro se hace en `node_new`, nunca ahí.

## Escenas y expresiones

`eval_expression` (propiedades de `.nscn`) tokeniza y parsea en el temp allocator y desvincula el resultado del AST (`detach_value` copia los strings de literales). `load_scene` libera el texto de la escena tras parsearla (`vfs_release`; los packs no se liberan porque son slices del pack).

## Reglas para código del motor (bindings)

1. Objetos nuevos para scripts: `ks.new_array()`, `ks.new_dict()`, `ks.new_callable()`, `ks.new_signal(name)`. Strings que se devuelven a un script y son una asignación nueva: `ks.gc_string(s)`. **Nunca** registrar un literal, un slice de otro string ni memoria del temp allocator.
2. Un string recibido de un script **no se guarda** sin `strings.clone` (puede liberarse en la siguiente recogida). Lo mismo para punteros a `Value`s.
3. Lo que el motor devuelva y viva en memoria propia (nombres, textos de nodo...) se entrega como copia: `text_value(s)` la hace, y para las propiedades de un nodo ya lo hace su `get` (`methods.odin`); `prop_get`, que es para el motor, no copia.
4. Si una estructura del motor retiene `Value`s entre fotogramas, debe marcarlos desde `gc_roots` o desde el `trace` de su `Native`. Las señales propias del motor se crean con `ks.new_signal` y se marcan por `trace`.
5. Los strings que devuelven métodos de strings/arrays no deben alias de otro string (`split`, indexar, `keys()` ya copian).

## Verificación

- `gc_frees_little_by_little` (`tests/kscript_test.odin`): 1 500 fotogramas creando y soltando cosas mientras se libera lo anterior; lo que se guardó sigue intacto.
- `tests/kscript_test.odin`: libera basura (arrays, dicts, strings, ciclos), conserva datos vivos tras varias recogidas con reutilización de memoria, comprueba que señales/callables/instancias sobreviven y que no se recolecta con un script en ejecución.
- `examples/gc_stress`: basura por fotograma + nodos con script que se crean y liberan + señales + Flux. 6 000 fotogramas, 749 recogidas, `keep` intacto, sin errores.
- Sólo basura de valores (9 000 fotogramas, 400 iteraciones/fotograma): memoria plana.

## Limitaciones conocidas

- Los AST de los scripts compilados (`.ks`) viven mientras viva el intérprete (están cacheados por ruta, y un archivo que no ha cambiado no se vuelve a compilar).
- En el editor (`edit_mode`) el GC no corre: los nodos se acumulan hasta cerrar (el editor no pasa por `step`).
- Sólo hay un GC global (un intérprete por proceso).
- Marcar no es incremental: recorre todo lo vivo de una vez (medio milisegundo con 3 000 nodos y sus scripts; milisegundos con decenas de miles de objetos).
- Las claves de `Dict` borradas con `erase` ya se liberan; los strings de literales del código fuente nunca se liberan (son del AST).
