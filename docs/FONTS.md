# Alfabetos y fuentes

Nuvia dibuja el texto de los `Label` con fuentes TTF/OTF.

- **Latin-1** (español, inglés, portugués, francés, alemán…) va en un atlas fijo y rápido, como siempre.
- **Cualquier otro carácter** (japonés, chino, coreano, cirílico, griego…) se rasteriza *bajo demanda*: la primera vez que aparece se dibuja en una página de atlas de 1024×1024 (hasta 8 páginas por fuente) y se reutiliza. 3.000 caracteres CJK a 14 px caben en una sola página.
- **Fuentes de respaldo**: si la fuente del `Label` no tiene un carácter, se prueba en las de `font_fallback`, en orden:

```
# project.nuvia
font_fallback = NotoSansJP-Regular.ttf, NotoSans-Regular.ttf
```

  También se edita en *Proyecto ▸ Ajustes ▸ Fuentes de respaldo*. Las rutas son relativas al proyecto y las fuentes viajan en el pack al exportar.
- La fuente **integrada** (la de los `Label` sin `font`) solo tiene ASCII: si el texto contiene alfabetos no latinos y hay `font_fallback`, ese texto se dibuja con la primera fuente de respaldo.
- Se admiten `.ttf`, `.otf` (CFF básico) y `.ttc` (se usa la primera fuente de la colección).

## Límites actuales (sin verificar en Android/Linux/macOS)

- **Sin shaping ni escritura de derecha a izquierda**: árabe, hebreo, devanagari o tailandés muestran los glifos sueltos y en orden lógico (sin ligaduras ni formas contextuales). Está en la fase exploratoria del plan (`docs/EDITOR_PLAN.md`).
- **Fuentes variables** (p. ej. Noto de Google Fonts con eje `wght`): se usa la instancia por defecto.
- Si una fuente llena sus 8 páginas, el resto de caracteres se muestra como `?` y se avisa una vez en la consola.
- El texto de la interfaz **del editor** sigue siendo Latin-1.
- Las fuentes se eligen por Label; todavía no hay fuente por idioma (la cadena de respaldo es global).
- No se incluye ninguna fuente CJK en el repositorio: añade la tuya (licencia OFL como Noto, M PLUS, etc.).
