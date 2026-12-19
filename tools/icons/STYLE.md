# Nuvia icon style (editor UI icons)

Flujo y reglas para los iconos SVG del editor. El agente de iconos solo escribe en `inbox/`; Claude (el principal) revisa,
mueve a `svg/` y actualiza `manifest.tsv`.

## Reglas de dibujo
- `viewBox="0 0 24 24"`, sin `width`/`height`. Márgenes de 2 px (zona viva 2..22).
- Estilo **contorno**: `fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"` en un `<g>`.
  Rellenos sólidos (`fill="currentColor"`) solo para acentos pequeños (puntos, puntas de flecha) o iconos de "estado" (play, stop, estrella llena).
- Una sola tinta: **`currentColor`** (el editor la tiñe). Prohibido usar colores fijos, degradados, filtros, texto, `<use>`, `transform`, `<style>`, `<image>`.
- Elementos permitidos: `path rect circle ellipse line polyline polygon g`. Huecos en rellenos = subpaths con regla even-odd.
- Legible a **16 px** (el editor los pinta a 16-22 px): nada de detalles de menos de 1.5 unidades, separación mínima entre trazos de 2 unidades, máximo ~6 trazos.
- Metáfora clara y reconocible, sin clonar el set de Godot ni de otro motor; formas redondeadas y amables (identidad Nuvia: "suave").
- Coherencia: mismo grosor, mismas esquinas (radio 2 en rectángulos), misma perspectiva en todos.
- Accesibilidad: `<title>` con el nombre en inglés dentro del `<svg>`.

## Entregas
- Un archivo por icono: `inbox/<nombre>.svg` (kebab-case, el de `manifest.tsv`, sin cambiarlo).
- `inbox/REPORT.md`: una línea por icono entregado: `nombre — qué representa — dudas`.
- Validar antes de entregar: `python tools/icons/svgtool.py check tools/icons/inbox` (debe dar todo `ok`) y mirar la hoja
  `python tools/icons/svgtool.py sheet tools/icons/inbox <ruta>.png` (se ve a 64/24/16 px sobre oscuro y claro).
- Las revisiones se piden por mensaje; se rehace el mismo archivo (no crear `-v2`).
