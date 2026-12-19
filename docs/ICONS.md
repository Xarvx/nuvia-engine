# Iconos del editor

Los iconos del editor son SVG propios (estilo contorno, trazo 2, esquinas redondas, `currentColor`) que se pintan teñidos.

```
tools/icons/STYLE.md        reglas de dibujo y de entrega
tools/icons/manifest.tsv    lista: nombre, estado, IC_ que reemplaza, descripción
tools/icons/inbox/          entregas sin revisar (las deja el agente de iconos)
tools/icons/svg/            iconos aceptados
tools/icons/svgtool.py      check | sheet | atlas
tools/icons/gen_map.py      manifest.tsv -> src/editor/icons_map.odin
src/editor/icons/           atlas generados (icons_16/24/32/48.png + icons.idx), se incrustan con #load
```

## Flujo (agente de iconos + revisión)

1. Se añaden filas `todo` a `manifest.tsv` (nombre en kebab-case, descripción de la metáfora).
2. El agente dibuja en `inbox/<nombre>.svg`, valida con `python tools/icons/svgtool.py check tools/icons/inbox`, mira la hoja (`svgtool.py sheet`) y escribe `inbox/REPORT.md`. No toca nada más.
3. Quien revisa mira la hoja de contacto, pide cambios por mensaje (se rehace el mismo archivo) o acepta: mueve el SVG a `svg/` y marca `accepted` en el manifest.
4. `python tools/icons/svgtool.py atlas` y `python tools/icons/gen_map.py` regeneran atlas y mapa; se recompila.

`draw_icon` (ui.odin) usa el SVG si el id tiene uno y cae al icono vectorial hecho a mano si no. Solo Pillow como dependencia; el subconjunto de SVG está en la cabecera de `svgtool.py`.
