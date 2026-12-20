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

## Árabe, hebreo y escritura de derecha a izquierda

Sin librerías externas (`src/uni/bidi.odin`, con tests en `tests/bidi_test.odin`):

- **Orden visual** (algoritmo bidireccional UAX #9 simplificado): la dirección del párrafo la decide el primer carácter fuerte; los números y los tramos latinos conservan su orden dentro del texto RTL; los paréntesis se espejan.
- **Árabe**: las letras toman su forma inicial, media, final o aislada y `لا` forma su ligadura, usando el bloque *Arabic Presentation Forms-B* (la fuente tiene que traer esos glifos; Noto Sans Arabic los trae). Persa/urdu: `پ چ ژ ک گ ی`.
- **Marcas** (tashkeel, p. ej. la *shadda*): se centran sobre la letra anterior.
- `Align.Left` sigue siendo "a la izquierda de la caja" también en texto RTL.
- Se decidió **no** integrar HarfBuzz/FriBidi: obligaban a compilar C/C++ para Windows, Linux, macOS y Android en el CI de plantillas y cubrir lo que el usuario pidió (árabe y hebreo) no los necesita. Siguen siendo la opción para devanagari o tailandés (shaping complejo) si algún día hace falta.

`examples/languages` trae ja, ru, ar y he con fuentes Noto (SIL OFL 1.1; sus licencias están junto a las fuentes en `fonts/`). Las cuatro son instancias estáticas (peso 400) sacadas de las fuentes variables de Google Fonts, porque stb_truetype solo lee la instancia por defecto de una fuente variable, que en algunas es el peso más fino.

## Límites actuales (sin verificar en Android/Linux/macOS)

- Sin shaping complejo: devanagari, tailandés, bengalí… muestran los glifos sueltos.
- Sin controles de incrustación/aislamiento bidireccionales (LRE, RLI…) ni posicionamiento fino de marcas (no se lee GPOS).
- **Fuentes variables**: stb_truetype solo usa la instancia por defecto. Si la fuente sale demasiado fina, genera una instancia estática (p. ej. con `fontTools.varLib.instancer`).
- Si una fuente llena sus 8 páginas, el resto de caracteres se muestra como `?` y se avisa una vez en la consola.
- El texto de la interfaz **del editor** sigue siendo Latin-1.
- Las fuentes se eligen por Label; todavía no hay fuente por idioma (la cadena de respaldo es global).
- Solo el ejemplo `languages` trae fuentes CJK/árabe/hebreo: tu juego debe incluir las suyas (licencia OFL como Noto, M PLUS, etc.).
