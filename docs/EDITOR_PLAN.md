# Plan de mejora del editor de Nuvia

> **Hecho, en lo esencial.** Se guarda porque explica por qué varias cosas son como son, y por las decisiones del final, que siguen en vigor. Cómo es el
> editor hoy se cuenta en [EDITOR.md](EDITOR.md), y lo que queda por hacer, en [ROADMAP.md](ROADMAP.md).

Objetivo: que hacer un juego entero ocurra **dentro de Nuvia** (textos, fuentes, entradas, ajustes, depuración), sin pelear con
encodings, CSV, Excel ni herramientas externas, conservando la identidad (ver `docs/IDENTITY.md`: nombres cortos por lo que
hacen, tono amable-técnico, nada de clonar Godot).

Alcance de este informe: análisis solo-lectura del repo (no se compiló ni se ejecutó el editor; todo "existe/falta" viene de leer
código y docs). Los tamaños de fuentes son aproximados y están marcados como **por verificar** (la búsqueda web no devolvió cifras
actuales de Google Fonts).

---

## 1. Inventario: lo que el editor YA tiene

Código editor: ~9.900 líneas en `src/editor/` (los más grandes: `panels.odin` 1386, `code_editor.odin` 1027, `editor.odin` 873,
`ui.odin` 768, `code_tools.odin` 671, `menus.odin` 577).

**Escena y nodos**
- Árbol con filtro, plegado, ojo de visibilidad, candado (`locked`), multiselección Ctrl/Shift, copiar/cortar/pegar entre escenas
  por portapapeles, doble clic/F2 para renombrar, DnD para reparentar (`tree_dnd`), menú contextual (`menus.odin: ctx_menu_popup`).
- Selector de nodos con favoritos/recientes/categorías/descripción (`node_picker`, `NODE_INFO`).
- Inspector por tipo de nodo, selector visual de rutas (`picker.odin`), campos numéricos arrastrables (clic o doble clic).
- Selección por rectángulo (`marquee.odin`) en 2D y 3D.

**Viewport**
- 2D (`viewport.odin`): Mano/Mover/Rotar/Escalar/Pintar TileMap, gizmos, imán configurable (4..64 px), Espacio+arrastrar, `F`.
- 3D (`viewport3d.odin`, `gizmo3d.odin`): orbitar, gizmos mover/rotar/escalar.

**Código (`code_editor.odin`, `code_tools.odin`, `code_multi.odin`, `code_complete.odin`, `sidelist.odin`, `search.odin`)**
- Resaltado KScript, pestañas de documentos, buscar/reemplazar, multicursor, cierre automático, comentar/duplicar/mover líneas,
  zoom con Ctrl+rueda, esquema (funciones/señales/vars) y lista de scripts, buscador global `Ctrl+P` con paleta `>`.
- Autocompletado con firma y cadenas contextuales (acciones, escenas, sonidos, rutas de nodo, señales).
- Diagnósticos heurísticos en vivo (`diagnostics.odin`, `doc_check`), tarjetas de ayuda (`docs.odin`, `cards.odin`).

**Proyecto y flujo**
- Pantalla de bienvenida (`welcome.odin`, `~/.nuvia/projects.txt`), ajustes del proyecto (`settings.odin`: nombre, escena
  principal, tamaño, orientación, FPS, renderer, AA, icono, paquete Android, versión, idiomas).
- Archivos en árbol con menús (crear/renombrar/borrar), exportación desde menú File, Play F5/F6 como proceso hijo con log en
  `.nuvia/play.log`, Pause/Resume vía fichero `.nuvia/control` (`engine.poll_control`, `g.control_path`).
- Consola con pestañas Output/Problems/Events (filtro, niveles, enlaces `archivo.ks:N`), visor de eventos (`events.odin`).
- Undo/redo por snapshots de escena serializada (`ed.undo`, `do_undo`, `commit_if_idle`), máx. 100 pasos.

**Idiomas (`translations.odin`, `lang.odin`, `engine/i18n.odin`)**
- Formato propio `.nlf` (`nlf_parse`/`nlf_write`), plurales (`plural_category`), huecos `{n}`/`{0}`/`{nombre}`.
- Pestaña Idiomas: tabla clave x idioma, celdas vacías en rojo, aviso de huecos distintos, filtro, "solo los que faltan",
  añadir/renombrar/borrar claves e idiomas, vista previa de idioma. Editor traducido en en/es/pt/fr/de (`lang/editor.nlf`
  la tabla es el propio archivo).
- Runtime: `tr()/tr_n()/Locale` en KScript, `Label.translate`.

**Interfaz**: escala 100-200 %, paneles redimensionables (`layout.odin`), tema oscuro, barra de título oscura, tooltips, render
por eventos (0 % CPU en reposo).

**Lo que NO hay (verificado por lectura/grep)**
- Nada de CSV/XLSX/PO/JSON en `src/` (el grep de `csv|xlsx|\.po` solo coincide con texto incidental). `tr_scan` en
  `translations.odin` solo lista archivos `.nlf`; no escanea textos de escenas/scripts.
- Fuentes: `engine/font.odin` hornea con `tt.BakeFontBitmap` un atlas fijo de `NUM_CHARS = 224` (U+0020..U+00FF, Latin-1). Sin
  CJK/cirílico/árabe/tailandés/devanagari, sin fuentes de reserva, sin shaping ni RTL. La fuente integrada (stb_easy_font) es ASCII.
- Acciones de entrada: tabla fija en `engine/engine.odin` (~línea 358: `ui_left`, `ui_right`...), sin registro por proyecto en el editor.
- Ajustes: ventana única plana (`settings_window`); no hay autoloads/singletons, ni gravedad global (la gravedad existe por
  nodo/mundo: `physics2d_gravity`, `physics3d_gravity` en `bindings.odin` ~432/470), ni opción de eje Y.
- Juego en ejecución: proceso aparte; el único canal editor->juego es el fichero `control` (pause/run). Sin consola en el juego,
  sin inspector en vivo, sin recarga en caliente.
- Sin depurador (puntos de ruptura, pasos) ni perfilador visual (solo log `perf:` de `engine.odin` con `NUVIA_PERF=1`).
- Sin plegado de código ni atajos reconfigurables; sin modo accesible (contraste, tamaño de fuente de UI independiente de la escala).

---

## 2. Qué pulir, cambiar o agregar

Leyenda: P1 hazlo primero / P2 después / P3 deseable. Esfuerzo S (<1 día) M (1-3 días) L (>3 días). Riesgo B/M/A.

### A. Alfabetos y fuentes (cimiento de todo lo demás)  -- P1
| # | Tarea | Pri | Esf | Riesgo |
|---|---|---|---|---|
| A1 | **Atlas dinámico por demanda** en `font.odin`: sustituir `BakeFontBitmap` por `tt.PackBegin/PackFontRange` o, mejor, rasterizado propio con `tt.GetCodepointBitmap`/`MakeCodepointBitmap` + empaquetado "shelf" en páginas 1024x1024 (A8, 1 byte/píxel). Se rasteriza un glifo la primera vez que aparece y se guarda en `map[rune]Glyph_Info`. | P1 | L | M |
| A2 | **Cadena de fuentes** (`font` + `fallback_fonts`): si el glifo no está (`FindGlyphIndex == 0`) se busca en la siguiente; por idioma (`font.ja = ...`) en project.nuvia o en el `.nlf` (`font.ja = fonts/NotoSansJP.ttf`). | P1 | M | B |
| A3 | Decodificar UTF-8 completo en `layout_text`/`line_width` (hoy se pliega a Latin-1 con `fold_rune`; la fuente integrada solo pinta ASCII+marcas). | P1 | S | B |
| A4 | Saltos de línea correctos: ruptura permitida entre ideogramas CJK, reglas de "kinsoku" mínimas (no empezar línea con `、。)`), palabra en espacios para el resto. | P2 | M | B |
| A5 | **RTL (árabe/hebreo)**: reordenado bidi (UAX #9 simplificado) + formas contextuales del árabe. stb_truetype NO hace shaping. Opciones: (a) tabla propia de formas de presentación U+FE70..FEFF y orden visual (sirve para árabe básico, no ligaduras avanzadas), (b) integrar HarfBuzz/FriBidi (dependencia fuera de `vendor:`, hay que discutirlo). | P2 | L | A |
| A6 | Devanagari/tailandés: requieren shaping (conjuntos, marcas combinantes). Tailandés se ve "aceptable" sin shaping si la fuente tiene posiciones de marcas; devanagari no. Declararlo límite documentado hasta decidir (b) de A5. | P3 | L | A |
| A7 | Caché de rasterizado a disco opcional (`.nuvia/fontcache`) y precalentado de las claves del idioma activo al cargar (evita tirones en el primer frame con texto largo). | P3 | M | B |
| A8 | Editor: selector de fuente con vista previa del texto en el idioma elegido; aviso "este idioma usa glifos que su fuente no tiene" en la pestaña Idiomas (se calcula barato con `FindGlyphIndex`). | P1 | S | B |

**Familias recomendadas (Google Fonts, licencia OFL)** -- tamaños orientativos, **por verificar** antes de empaquetar:
- Latino/cirílico/griego: *Noto Sans* / *Noto Serif* (~0,5-1 MB por estilo estático; la variable puede pasar de 2 MB). Alternativas
  con más personalidad: *Inter*, *Nunito* (suave, encaja con "aspecto suave"), *Fira Sans*. Cirílico incluido en las tres.
- Japonés: *Noto Sans JP* / *Noto Serif JP* (≈4-6 MB estática por peso; ≈9-10 MB variable). Alternativa liviana: *M PLUS Rounded 1c*
  (redondeada, ≈2-3 MB por peso; casa con el aspecto suave) o *Zen Maru Gothic*.
- Chino simplificado/tradicional: *Noto Sans SC* / *TC* (≈5-8 MB cada una). Coreano: *Noto Sans KR* (≈4-6 MB; una fuente OTF de Noto Sans CJK por idioma ronda 4,6 MB según fuentes
  públicas antiguas).
- Árabe: *Noto Sans Arabic* / *Noto Naskh Arabic* (~0,2-1 MB). Hebreo: *Noto Sans Hebrew* (~100 KB).
- Devanagari: *Noto Sans Devanagari* (~0,3-1 MB). Tailandés: *Noto Sans Thai* (~0,1-0,5 MB; *Sarabun* alternativa).
- Fuentes **CJK pesan**: no incrustarlas en el binario del editor. Plan: carpeta `fonts/` del proyecto; el asistente "Añadir idioma"
  ofrece **descargar la fuente recomendada** (requiere permiso explícito del usuario; mostrar nombre, origen y tamaño) o elegir una
  local. El export solo incluye las fuentes de los idiomas que el juego lista. Opcional (P3): *subsetting* en export (pyftsubset
  externo no, así que hacerlo propio solo tras A1: recortar la TTF a los codepoints usados en los `.nlf`; solo si el formato glyf lo
  permite; riesgo alto, mejor posponer).
- Licencia: todas OFL 1.1 -> redistribuibles dentro del juego; incluir el texto OFL en el export (ya se hace con IBM Plex/JetBrains
  en `src/editor/fonts/`).

**Memoria con miles de glifos**: un glifo CJK a 24 px en A8 ≈ 500 B; 5.000 glifos ≈ 2,5 MB por tamaño de fuente. Con páginas 1024^2
(1 MB) el uso real es de 1-4 páginas por tamaño. Puntos de control: (1) clave de atlas = (fuente, tamaño, codepoint), (2) un tope
por fuente (p. ej. 8 páginas) con **evicción LRU por página** cuando se llena (re-rasterizar al volver a necesitarse), (3) tamaños
agrupados (redondear a enteros pares) para no multiplicar atlas con animaciones de escala, (4) subida a GPU solo del rectángulo
nuevo (`SDL_UpdateTexture`), no de toda la página. Datos de la TTF: cargarla una sola vez (`vfs_read`) y mantenerla en memoria
(CJK: 4-10 MB residentes; vigilar en Android gama baja).

### B. Localización completa dentro del engine  -- P1/P2
Hoy: `.nlf` + pestaña tabla. Falta cerrar el circuito "escribo el texto en el Label -> aparece en la tabla -> se traduce -> se prueba".

| # | Tarea | Pri | Esf | Riesgo |
|---|---|---|---|---|
| B1 | **Extracción automática** de textos: escanear `.nscn` (propiedad `text` de Label/TouchButton con `translate=true`) y `.ks` (`tr("...")`, `tr_n("...")`) y proponer claves nuevas en la tabla ("Encontrados 12 textos sin clave"). Reusar el parser `ks.parse_script` (ya usado por `doc_check`). | P1 | M | B |
| B2 | **Claves sin usar / faltantes**: informe "Usadas / Faltan en idioma X / Huérfanas" (cruza B1 con `nlf`). Botón "Borrar huérfanas" con confirmación. Mostrar en Problems y en Ajustes de idioma. | P1 | M | B |
| B3 | **Importar/exportar CSV** (UTF-8 con BOM opcional, separador `,` o `;` elegible, comillas RFC 4180) para entregar a traductores. Columnas: `key,note,en,es,...,en.one,en.other`. Reimportar con "vista previa de cambios" (nuevas / cambiadas / en conflicto) antes de aplicar. | P1 | M | B |
| B4 (hecho) | **Exportar/importar XLSX**: un XLSX es un ZIP con XML; escribir (y leer) hoja simple es viable sin dependencia nueva (ya existe ZIP propio en `export_android.odin` para escribir; para leer hace falta *inflate*: stb_image_write incluye deflate, pero inflate hay que escribirlo o usar `core:compress/zlib` de Odin, que SÍ existe en el SDK). | P2 | M | M |
| B5 (hecho) | **PO/POT** (gettext): importar/exportar con plurales (`msgid_plural`, `Plural-Forms`) y contexto (`msgctxt` = nota). Para equipos que ya usan Poedit/Weblate/Crowdin. | P2 | M | B |
| B6 | **JSON plano** (clave -> idioma -> texto) para herramientas web / pipelines. Fácil (`core:encoding/json`). | P2 | S | B |
| B7 | **Vista tabla mejorada**: columnas ancladas (clave), ordenar, filtro por idioma, multi-selección, buscar/reemplazar en la tabla, deshacer (la tabla no usa el undo del editor: hoy `tr_save` escribe directo), copiar/pegar bloque de celdas desde Excel (TSV por portapapeles: pegar desde Excel = TSV, muy barato y muy útil). | P1 | M | B |
| B8 | **Pseudolocalización**: idioma virtual `xx` (calculado, no guardado) que acentúa y alarga ~30-40 % (`[!!! Ĥéļļö ŵöŕļď !!!]`) para ver textos recortados o sin clave. Se elige como idioma de vista previa. | P1 | S | B |
| B9 (parcial: aviso por longitud) | **Vista previa de longitud**: en la tabla, barra "ancho renderizado vs. ancho del Label" (usa `line_width`/`layout_text` con la fuente del Label); aviso si desborda su caja (Label con `box_w`). Y "ver en escena": cambiar el idioma de la escena abierta en el viewport (el visor ya tiene vista previa de idioma). | P2 | M | M |
| B10 | Contexto/notas y capturas: campo `note` ya existe en el formato; añadir "dónde se usa" automático (lista de `archivo:línea` de B1) y estado por celda (nuevo / traducido / revisado) como metadatos opcionales en el `.nlf` (compatible hacia atrás). | P3 | M | B |
| B11 | Traducción de nombres de idioma/fuentes por idioma; plurales completos CLDR (hoy ja/zh/ko = other, ru/uk/pl/ar ya). Formato de fecha/número por `Locale` (`Locale.format_number`, `format_date`). | P3 | M | B |
| B12 | Seguridad de codificación: el parser acepta BOM; añadir detección/aviso de bytes inválidos UTF-8 al importar (lo que causa "mojibake") y normalizar a UTF-8 sin BOM al guardar. | P1 | S | B |

### C. Consola de desarrollador y edición en ejecución  -- P1/P2
Arquitectura recomendada: **la consola vive en el motor** (no en el editor), así sale también en el juego exportado (activable con
`debug = true`). Una sola implementación sirve a: tecla de acceso (`` ` `` o F1) en el juego, consola del editor y control remoto.

| # | Tarea | Pri | Esf | Riesgo |
|---|---|---|---|---|
| C1 | **Consola del juego** `engine/devconsole.odin`: overlay con historial (flechas, persistente en `.nuvia/`), autocompletado de comandos, salida con niveles (reusa filtro del editor). Comandos incorporados: `help`, `set <ruta> <valor>`, `get`, `call <función>`, `lang <código>`, `scene <ruta>`, `timescale`, `gravity`, `fps`, `tree`, `quit`. | P1 | L | M |
| C2 | **Registrar comandos desde scripts**: `Console.register("spawn", callable, "Crea un enemigo")` y `Console.print/ error`. Un global `Console` en `bindings.odin` (patrón de `Audio`/`Locale`). Los argumentos llegan tipados por anotaciones de la función. Variables expuestas: `Console.watch("vidas", func)` / `@console var vidas`. | P1 | M | B |
| C3 | **Evaluar KScript en línea** (`> player.position = Vec2(10,10)`): ya existe intérprete; falta modo "REPL" con el scope de la escena. Límite de pasos ya existe. Deshabilitar en export release por defecto (seguridad/cheats). | P2 | M | M |
| C4 | **Canal editor<->juego bidireccional**: hoy solo `control` por fichero (poll cada 12 frames). Pasar a socket local TCP (`core:net`) o tubería con mensajes JSON-línea: el editor manda comandos y recibe el árbol. Mantener el fichero como respaldo. Móvil: solo la consola interna (sin socket). | P2 | L | M |
| C5 | **Árbol e inspector en vivo** ("Remoto"): pestaña que muestra el árbol del juego en ejecución (nodos, propiedades), editar propiedades, mover con gizmo, añadir/borrar nodos, ver señales. Los cambios NO se guardan en la escena (botón "Copiar a la escena" como idea P3). Requiere serialización del árbol (reusar `scene_to_string`) y un protocolo de propiedades por nombre (ya existe en `bindings.odin`: get/set por nombre). | P2 | L | A |
| C6 | **Cambiar idioma en runtime** desde la consola (`lang es`) y desde un desplegable en el editor "Remoto"; ya existe `Locale.language` (setter) -> solo cableado + refrescar Labels y fuentes (A2). | P1 | S | B |
| C7 | **Recarga en caliente** de `.ks`, `.nlf` y texturas al guardar (el juego vigila mtime o el editor lo ordena por C4). Muy valiosa para depurar textos/interfaces. | P2 | M | M |
| C8 | Overlay de depuración: FPS, `perf:` (ya medido en `engine.perf`), objetos GC (`Game.gc_objects`), cajas de colisión, ejes, tamaño de texto/rectángulos de UI. Toggle con consola `debug draw on`. | P2 | M | B |

### D. Ajustes del proyecto, singletons y entrada  -- P1/P2
| # | Tarea | Pri | Esf | Riesgo |
|---|---|---|---|---|
| D1 (hecho) | **Seccionar la ventana de ajustes** (`settings_window`, hoy lista plana): barra lateral con General, Pantalla, Física, Entrada, Idiomas, Globales (autoload), Exportar, Avanzado. Buscador de ajustes. | P1 | M | B |
| D2 (hecho) | **Mapa de acciones** (Entrada): tabla acción -> teclas/botones/ejes, "pulsa una tecla para asignar", `deadzone`. Se guarda en `project.nuvia` (o `input.nuvia`) y reemplaza la tabla fija de `engine.odin`; las `ui_*` quedan como valores por defecto editables. Autocompletado de `Input.is_action_pressed("...")` ya consulta acciones: pasaría a leer esta tabla. | P1 | M | B |
| D3 (hecho: sin "Globals" reservado) | **Globales / singletons ("autoload")**: lista de scripts/escenas que se instancian al inicio y cuelgan de la raíz; accesibles por nombre (`Globals.vidas`), con orden. Nombre sugerido: **`Globals`** (el usuario propuso "EngineGlobals"; más corto y claro: `Game` ya existe para el motor, así que `Globals` para los del juego; si quiere separarlos, `Settings`/`Config` para ajustes). | P1 | M | M |
| D4 | **Gravedad global**: ajuste de proyecto `gravity` (2D en unidades de la escena, 3D Vec3) que alimenta `physics2d_set_gravity`/`physics3d_set_gravity` al iniciar y se expone como `Physics.gravity`/`Globals`. Los nodos con `gravity_scale` multiplican (ya existe en 3D). | P1 | S | B |
| D5 | **Eje Y configurable**: `y_axis = down` (actual, convención 2D de SDL/Godot) o `up`. Decisión de arquitectura: aplicar como **inversión en la frontera** (render, cámara, gizmos del editor, `position` expuesto a KScript, `Input` del ratón, `Physics2D`/Box2D internamente siempre abajo) en vez de tocar el motor entero. Riesgo: ángulos y rotación cambian de sentido; TileMap, Camera2D, juntas, y todos los ejemplos. Hacer un campo `world_y_up` al crear el proyecto (por defecto nuevo = arriba, según preferencia del usuario) y que los proyectos existentes queden en `down` sin migrar. | P2 | L | A |
| D6 | Crear proyecto **vacío o con ejemplo** (opción en `welcome.odin`, por defecto vacío). | P1 | S | B |
| D7 | Capas de colisión con nombres (ya en roadmap), orden de capas de render, escena principal por plataforma, ajustes por plataforma (override). | P3 | M | B |
| D8 (hecho) | Versionado/migración: número `format = N` en `project.nuvia` para poder migrar cuando cambien D2/D3/D5. | P1 | S | B |

### E. Flujo de assets  -- P2
- Importador con panel (hoy: arrastrar imagen al Sprite2D elegido desde Archivos). Añadir: vista previa miniatura en Archivos
  y en `picker.odin` (hoy lista de texto), recorte/atlas de hojas de sprites (grid -> `AnimatedSprite2D` frames), vista previa de audio con
  play, **buscar usos** ("¿quién referencia esta textura?" y avisos al renombrar: hoy "Renombrar no actualiza las rutas", ver
  EDITOR.md línea 128). Renombrar/mover con actualización de referencias en `.nscn`/`.ks` = **P1 S/M**, es el dolor más comparable al de
  encodings: evita romper el proyecto. | P1 (referencias) / P2 (resto) | M | M
- Detector de assets huérfanos y de rutas rotas (informe, como B2 pero para archivos). | P2 | S | B
- Mensaje claro cuando falte el import/formato (WAV/OGG/PNG soportados hoy; documentar y convertir con aviso). | P3 | S | B

### F. Depurador / perfilador  -- P2/P3
- F1: **Perfilador** en el editor: gráfica de frame time (CPU render vs. lógica vs. física) desde el canal C4; tabla de nodos más caros
  y scripts más lentos (contador por función en el intérprete; el límite de pasos ya cuenta instrucciones). P2, L, riesgo M.
- F2: **Puntos de ruptura y pasos** en KScript (tree-walking: viable pausando en `exec_stmt`; mostrar variables locales). P3, L, riesgo A.
- F3: Panel "Errores del juego" que agrupa por `archivo:línea` con contador (hoy Output plano; ya hay enlaces). P2, S, riesgo B.
- F4: Memoria: contadores de texturas/atlas/fuentes (importante tras A1) y GC (`gc_objects`). P3, S.

### G. Undo, atajos, accesibilidad, calidad de vida  -- P2/P3
- G1: **Undo por comandos o diffs** en lugar de snapshots completos (`ed.undo` guarda escenas serializadas; en escenas grandes cada paso copia todo; límite 100). P3, L, riesgo M. **Hecho**: cada paso guarda solo las líneas que cambian (`engine/textdiff.odin`), límite 500.
- G2: El editor de Idiomas, ajustes y scripts entran al mismo historial de deshacer (hoy solo escena y texto del script). P2, M.
- G3: **Atajos reconfigurables** (tabla en `layout.odin`/`editor.odin` `Key_Command` -> `~/.nuvia/keys.txt`) y buscador de atajos en la paleta (ya existe paleta con atajos mostrados). P2, M.
- G4: Plegado de bloques en el código; ir a definición (`F12`), renombrar símbolo, minimapa opcional. P2/P3, M cada una.
- G5: **Accesibilidad**: tamaño de UI independiente de la fuente del código, tema de alto contraste y modo daltónico para colores de
  diagnóstico (rojo/amarillo/azul se distinguen por icono además de color: ya hay icono en el margen), navegación completa por teclado en
  diálogos, tooltips no solo con ratón, opción "reducir movimiento" (parpadeo del cursor, tweens de UI). Y: textos del editor no
  solo en 5 idiomas -> añadir ja/zh/ko/ru **solo cuando A1/A2 estén listos** (el editor usa IBM Plex: Latin; necesita fuente de
  reserva igual que el motor). P2, M.
- G6: Corregir **parpadeo de textos al seleccionar un nodo** (reportado por el usuario): sospecha razonable (no verificada en este
  informe): hay textos que se recalculan con `fmt.tprintf` o se reconstruyen por frame (`T()` busca en tabla y el inspector cambia de
  layout al cambiar la selección en un frame) y el render por eventos (`SDL_WaitEventTimeout`) puede dibujar un frame intermedio sin
  datos de `tree_rects_prev`. Acción: reproducir con `NUVIA_EDITOR_SHOT_FRAMES`, comparar frames consecutivos, y forzar un segundo
  repintado tras cambio de selección. P1, S/M, riesgo B.
- G7: **Arrastrar para redimensionar paneles**: el usuario reporta que la línea azul aparece pero no arrastra; `layout.odin` dice
  que las barras "se arrastran". Verificar en la ventana real el orden de eventos (¿la barra se dibuja bajo otro `mu.Container` que
  se come el ratón?). P1, S, riesgo B.

### H. Otros
- Ayuda/Docs integrados: tarjetas existen solo en inglés (`docs.odin`); traducirlas (la ayuda es parte del flujo).
- Plantillas de proyecto (vacío, plataformas 2D, 3D, táctil) en el asistente de "Nuevo proyecto".
- Publicar/versionar: botón "Exportar todo" a las plataformas instaladas, con checklist previa (scripts compilan, claves de idioma completas, fuentes presentes, icono).

---

## 3. Referencias: cómo lo resuelven otros y qué copiar como idea

| Herramienta | Qué hace | Idea para Nuvia (no clon) |
|---|---|---|
| **Godot** | Tabla CSV (clave + columna por idioma) y PO/gettext; el editor genera POT desde escenas y `tr()` (desde 4.0); `auto_translate` de Controls; plurales y contexto en PO. Fuentes con *fallback* y variación por idioma. | Ya imitamos la clave-como-texto. Copiar: **extracción automática de escenas/scripts** (B1) y **fallback de fuentes por idioma** (A2). Evitar: CSV como formato principal (frágil: comas, comillas, BOM) -> `.nlf` es el nativo; CSV/PO solo como importación/exportación. |
| **Unity Localization** | *String Tables* por idioma, *Smart Strings* (`{n:plural:...}`), *Locale Selector*, **pseudo-locale** integrado, sincronización con Google Sheets, tablas de assets por idioma (texturas/audio), vista previa de la longitud. | Pseudolocalización (B8), **assets por idioma** (una clave puede apuntar a otra textura/audio: `tr_asset("flag")`, P3), hojas de cálculo vía CSV/XLSX/TSV (B3, B4, B7). Evitar: sistema complejo con muchas tablas. |
| **Unreal String Tables / Localization Dashboard** | Panel central: *gather* de textos del proyecto (escenas, blueprints, código), **conteo de palabras**, estado de traducción por cultura, export/import PO, compilación. | **Gather** (B1/B2) y panel de estado con porcentajes por idioma (completado %, palabras: útil para presupuestar traducción). Evitar el flujo de "compilar" separado. |
| **Crowdin / Lokalise / Weblate** (plataformas) | Formato estándar de intercambio (PO, XLIFF, JSON, XLSX), memoria de traducción, contexto con capturas, glosarios, estados (nuevo/traducido/revisado), límites de caracteres. | Intercambio PO/XLSX/JSON (B4-B6), **notas + estado por celda** (B10), **límite de caracteres** por clave (campo `max=40` en el `.nlf` y aviso en la tabla), y capturas automáticas de la escena para el traductor (P3, con `save_screenshot`, ya existe `NUVIA_SHOT`). No integrar APIs de pago; un flujo de archivos basta. |
| **Xcode/Android Studio** | Pseudolocalización, vista previa en múltiples idiomas a la vez, lint de recursos sin usar o faltantes. | B8, vista previa "N idiomas lado a lado" (P3), lint B2. |
| **Poedit** | Edición cómoda lado a lado original/traducción, memoria. | Panel de detalle de clave en la pestaña Idiomas (original arriba, editar abajo, texto largo multilínea). |

Recomendaciones de compatibilidad: guardar siempre **UTF-8 sin BOM** en `.nlf`/PO, **UTF-8 con BOM** al exportar CSV para Excel
(Excel lo necesita para tildes/CJK), permitir elegir separador (`;` en configuraciones regionales hispanas), y TSV por portapapeles
para el 80 % de casos (pegar y copiar entre Nuvia y Excel/Sheets sin archivos intermedios).

---

## 4. Plan por fases

**Fase 0 -- Arreglos rápidos (1-2 días).** G6 parpadeo, G7 redimensionado de paneles, D6 proyecto vacío, D4 gravedad global, B12 UTF-8,
D8 `format` en `project.nuvia`. *Hecho cuando*: sin parpadeo al seleccionar (comparar capturas de 5 frames), la barra arrastra, el
asistente ofrece "vacío" por defecto, la gravedad global está en Ajustes y `Physics`.

**Fase 1 -- Fuentes y alfabetos (cimiento; 1-2 semanas).** A3, A1, A2, A8; fuentes recomendadas añadidas como opción descargable (A, con
permiso). Dependencia: ninguna. *Hecho cuando*: `examples/languages` incluye ja, ru y ar (solo mostrar glifos sueltos), un Label con 3.000
glifos CJK distintos no pasa de 4 páginas de atlas, sin tirones > 8 ms al primer renderizado, se documenta el límite de shaping.

**Fase 2 -- Localización de punta a punta (1-2 semanas).** B1, B2, B7 (incl. pegar TSV), B3, B8, B6, C6 (cambio de idioma en runtime). Depende de
la Fase 1 para ver los idiomas CJK. *Hecho cuando*: el flujo "escribo un Label -> Extraer -> exporto CSV -> edito en Excel -> importo con vista previa
-> pruebo en pseudo-idioma" funciona sin salir de Nuvia y con tildes/CJK intactos; informe de claves faltantes/sin usar.

**Fase 3 -- Ajustes, entrada y globales (1-2 semanas).** D1, D2, D3, (D4 ya), E (renombrar actualizando referencias). *Hecho cuando*:
un proyecto vacío puede definir acciones propias en la UI (sin editar texto), un autoload accesible por nombre en cualquier script, y
renombrar un archivo no rompe referencias.

**Fase 4 -- Consola y edición en ejecución (2-3 semanas).** C1, C2, C8, luego C4+C5+C7 (canal, árbol remoto, recarga en caliente).
Dependencia: Fase 2 (comando `lang`) y D3 (variables globales visibles). *Hecho cuando*: tecla de consola en el juego exportado de
debug, comando registrado desde un script, `lang es` en vivo, el editor muestra el árbol del juego corriendo y edita una posición.

**Fase 5 -- Interoperabilidad y pulido (según tiempo).** B4 (XLSX), B5 (PO), B9, B10, E resto, F1, G2-G5, traducciones del editor a ja/zh/ko/ru,
D5 (eje Y). *Hecho cuando*: cada tarea tenga ejemplo en `examples/`, doc en `docs/` y tarjeta de ayuda en `docs.odin` (regla de
identidad).

**Fase 6 -- Exploratorio.** A5/A6 (RTL y shaping complejo) tras decidir dependencia, F2 depurador, G1 undo por diffs, assets por idioma.

Orden recomendado: 0 -> 1 -> 2 -> 3 -> 4 (se puede intercambiar 3 y 4). Cada fase deja el editor usable; ninguna requiere reescribir
`ui.odin` ni el formato `.nlf` (solo extensiones compatibles hacia atrás).

### Riesgos transversales
- **Rendimiento en Android gama baja**: A1 (rasterizado en el hilo principal) -> precalentar y limitar páginas; consola/overlay desactivados en release.
- **Compatibilidad de proyectos**: D2/D3/D5 cambian `project.nuvia` -> campo `format` + valores por omisión que preserven el comportamiento actual.
- **Dependencias**: HarfBuzz/FriBidi (A5) y cualquier descarga de fuentes requieren su aprobación; `CLAUDE.md` pide discutirlo.
- **Pruebas**: no hay tests de UI; añadir tests puros en `tests/` para parsers (CSV/PO/XLSX/`.nlf`), cadena de fuentes y empaquetado de atlas (lógica sin SDL).
- **Verificación**: lo de Linux/Android/macOS sigue "sin verificar"; marcar así en `docs/EXPORT.md` al llegar.

---

## 5. Decisiones que necesito de ti

1. **Alcance de alfabetos**: ¿CJK + cirílico + griego en Fase 1 y árabe/hebreo/devanagari/tailandés en Fase 6 (con dependencia opcional de HarfBuzz)? ¿O árabe antes?
2. **Fuentes**: ¿aceptas el modelo "descarga opcional con permiso, por idioma" en vez de incluir CJK en el binario (que sumaría ~20-30 MB)? ¿Fuente por defecto de los juegos: *Noto Sans* o una más suave (*Nunito* + *M PLUS Rounded 1c* para ja)?
3. **Formato de localización**: confirmar `.nlf` como nativo y CSV/XLSX/PO/JSON solo como import/export (recomendado) en lugar de adoptar uno de ellos como principal.
4. **Eje Y**: ¿"arriba positivo" por defecto en proyectos nuevos y "abajo" en los existentes? ¿Lo tratamos como P2 (L, riesgo alto) o lo adelantamos antes de que haya más contenido?
5. **Nombre del singleton**: `Globals` (propongo) vs. `EngineGlobals` vs. `Config`; y si gravedad vive ahí (`Globals.gravity`) o en `Physics.gravity`.
6. **Consola**: ¿incluida en builds exportados por defecto desactivada (activable con `debug = true`) o solo en el editor/juego en modo debug?
7. **Edición en vivo** (C5): ¿el editor remoto puede *escribir* en el juego (peligro de desincronizar) o solo inspeccionar al principio?
8. **Idiomas del editor**: ¿añadir ja/zh/ko/ru a la UI del editor (requiere Fase 1) o primero solo el motor?
9. Prioridad entre **extracción automática (B1)** y **importar CSV/XLSX (B3/B4)** si hay que elegir una sola cosa para el primer entregable de localización.
10. ¿Hay presupuesto para integrar una dependencia de shaping y para la descarga de fuentes en línea (requiere permiso en cada descarga)?

## Decisiones aprobadas (usuario)

- Plan aprobado en general.
- Singleton de globales: no usar nombres comunes (`Globals`, `Config`) para no bloquear palabras que el desarrollador querrá usar. Se propone `Nuvia` (p. ej. `Nuvia.version`, `Nuvia.locale`) para datos del motor; las variables globales del proyecto irán por autoloads con nombre elegido por el desarrollador.
- La gravedad vive en `Physics2D.gravity` (y su valor por defecto del proyecto en Ajustes), no en un singleton aparte.
- **Konsole** (nombre decidido por el usuario): consola de desarrollador del juego; vivirá como singleton `Konsole` en KScript y en el código. Requisitos de seguridad para la Fase 4:
  - Disponible por defecto en ejecuciones de depuración (`nuvia run`, Play del editor, exportación "debug").
  - En exportaciones *release* queda **apagada y sin posibilidad de activarse**: el exportador escribe `konsole = off` en el manifiesto del pack y el runtime solo mira ese valor (no hay tecla, argumento de línea de comandos ni variable de entorno que lo cambie en release).
  - Si el desarrollador la quiere en release lo decide él en Ajustes del proyecto (`konsole = on`), con activación propia (combinación configurable y contraseña opcional guardada como hash) y comandos limitados a los que registre el propio juego (`Konsole.register`); los comandos del motor que modifican el juego (editar nodos, variables, `lang`) solo existen en depuración.
  - Con la consola apagada, `Konsole.*` existe pero todas sus llamadas son no-ops silenciosos, para que los scripts no se rompan al exportar.
  - Pruebas obligatorias antes de dar la fase por hecha: exportar release y comprobar que ninguna vía la activa; script que llama `Konsole.register` en release no falla.
