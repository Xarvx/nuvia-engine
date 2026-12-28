# Alfabetos y fuentes

Nuvia dibuja el texto de los `Label` con fuentes TTF/OTF.

- **Tan nítidas como la pantalla**: cada letra se dibuja con el tamaño que va a tener en ella. Las de un juego de 640×360 a pantalla completa no son letras pequeñas agrandadas. Dónde va cada una y lo que ocupa un texto (`text_size`) no cambia por eso. Mientras un texto crece, o la cámara se acerca, valen las que ya tenía; al pararse se dibujan justas.
- Cada letra se dibuja **la primera vez que hace falta** en unas láminas de 1024×1024 que comparten todas las fuentes y todos los tamaños (hasta 8, 32 si no bastan), y después se reutiliza: una pantalla llena de texto cuesta unas pocas llamadas de dibujo. 3.000 caracteres CJK a 14 px caben en una sola lámina.
- Un archivo de fuente se lee una vez, aunque se use a muchos tamaños.
- **Un texto que no cabe** en el ancho de su caja (`size.x`) sigue en la línea siguiente con `wrap = true`, por palabras enteras; `text_size` dice lo que ocupa todo. El chino y el japonés, que no llevan espacios, se cortan entre letras, sin empezar nunca una línea con el signo que cierra una frase.
- **Contorno**: `outline` (de cuántos píxeles) y `outline_color`, para que un texto se lea sobre cualquier fondo. También en los `TouchButton`.
- **Fuentes de respaldo**: si la fuente del `Label` no tiene un carácter, se prueba en las de `font_fallback`, en orden:

```
# project.nuvia
font_fallback = NotoSansJP-Regular.ttf, NotoSans-Regular.ttf
```

  También se edita en *Proyecto ▸ Ajustes ▸ Fuentes de respaldo*. Las rutas son relativas al proyecto y las fuentes viajan en el pack al exportar.
- La fuente **integrada** (la de los `Label` sin `font`) son letras finas hechas de rayas, para que un juego pueda decir algo desde el primer minuto. Tiene los signos de los idiomas de Europa que usan el alfabeto latino (`ñ é ü ç ø ł ő ş ž ß æ ¿ ¡ « » …`); si el texto lleva otros alfabetos y hay `font_fallback`, ese texto se dibuja entero con la primera fuente de respaldo.
- Se admiten `.ttf`, `.otf` (CFF básico) y `.ttc` (se usa la primera fuente de la colección). Un `.woff` es una fuente comprimida para páginas web: hay que convertirla antes.
- Un archivo que falta, está cortado o dañado se avisa **una vez**, con el motivo, y ese texto usa las letras integradas. Mientras desarrollas se vuelve a mirar cada segundo: cuando el archivo aparece, el texto cambia solo.

## Árabe, hebreo y escritura de derecha a izquierda

Sin librerías externas (`src/uni/bidi.odin`, con tests en `tests/bidi_test.odin`):

- **Orden visual** (algoritmo bidireccional UAX #9 simplificado): la dirección del párrafo la decide el primer carácter fuerte; los números y los tramos latinos conservan su orden dentro del texto RTL; los paréntesis se espejan.
- **Árabe**: las letras toman su forma inicial, media, final o aislada y `لا` forma su ligadura, usando el bloque *Arabic Presentation Forms-B* (la fuente tiene que traer esos glifos; Noto Sans Arabic los trae). Persa/urdu: `پ چ ژ ک گ ی`.
- **Marcas** (tashkeel, p. ej. la *shadda*): se centran sobre la letra anterior.
- `Align.Left` sigue siendo "a la izquierda de la caja" también en texto RTL.
- El árabe y el hebreo no usan HarfBuzz: bastan las tablas propias. Las escrituras que sí necesitan un shaper (devanagari, tailandés...) están en la sección siguiente.

`examples/languages` trae ja, ru, ar y he con fuentes Noto (SIL OFL 1.1; sus licencias están junto a las fuentes en `fonts/`). Las cuatro son instancias estáticas (peso 400) sacadas de las fuentes variables de Google Fonts, porque stb_truetype solo lee la instancia por defecto de una fuente variable, que en algunas es el peso más fino.

## Límites actuales (sin verificar en Android/Linux/macOS)

- Devanagari, tailandés, bengalí… solo se dibujan bien en un build con HarfBuzz (ver abajo); sin él muestran glifos sueltos.
- Sin controles de incrustación/aislamiento bidireccionales (LRE, RLI…) ni posicionamiento fino de marcas (no se lee GPOS).
- **Fuentes variables**: stb_truetype solo usa la instancia por defecto. Si la fuente sale demasiado fina, genera una instancia estática (p. ej. con `fontTools.varLib.instancer`).
- Cuando las láminas se llenan (muchas fuentes, tamaños muy grandes o miles de caracteres), se vacían entre un fotograma y otro y las letras se vuelven a dibujar según hacen falta. Una letra más grande que una lámina no se ve.
- Solo el ejemplo `languages` trae fuentes CJK/árabe/hebreo: tu juego debe incluir las suyas (licencia OFL como Noto, M PLUS, etc.).

## Fuentes por idioma

Los caracteres Han se dibujan distinto en japonés, chino simplificado y tradicional, así que cada idioma necesita su fuente primero. En `project.nuvia`:

```
font_fallback = fonts/NotoSans.ttf, fonts/NotoSansJP.ttf     # general: lo que ningún idioma pide
font_fallback.ja = fonts/NotoSansJP.ttf                      # en ja se prueba esta primero
font_fallback.zh-TW = fonts/NotoSansTC.ttf
font.es = fonts/NotoSans.ttf                                 # fuente de los Label que no eligen la suya
```

- Se busca el idioma exacto (`zh-TW`), luego sin región (`zh`); después se añade la lista general.
- `font.<idioma>` solo afecta a los Label **sin** fuente propia.
- En el editor: **Proyecto > Ajustes del proyecto > Idiomas > Fuentes por idioma** (una fila por idioma: código, fuente y fuentes de respaldo).
- Al cambiar `Locale.language` los textos se redibujan con la nueva lista (las letras que ya se habían dibujado con otra se buscan de nuevo). Código: `engine/font_i18n.odin`. Ejemplo: `examples/languages`.

## Escrituras complejas con HarfBuzz (devanagari, bengalí, tamil, tailandés, laosiano, jemer, birmano, tibetano...)

Con la librería presente (`tools/harfbuzz/README.md`) el texto de un `Label` que contiene esas escrituras se pasa por HarfBuzz:
conjuntos de consonantes, matras que se reordenan (la *i* de `कि`), marcas encima/debajo (tailandés, `น้ำ`), etc.

- Cada línea se divide en tramos de una sola escritura (el latín y los signos se quedan con su tramo); cada tramo usa la primera
  fuente que tiene todos sus caracteres (la del `Label`, luego `font_fallback`). Así `"Hello नमस्ते"` mezcla Latin y devanagari.
- Los glifos se dibujan por **número** (no por carácter) en las mismas láminas que las demás letras.
- Hace falta una fuente que cubra la escritura (Noto Sans Devanagari / Thai / Bengali...; en Windows sirven Nirmala UI y Leelawadee UI
  para probar, pero no se pueden redistribuir con el juego). Ponla en `font` o en `font_fallback`.
- No se usa para texto de derecha a izquierda (árabe/hebreo siguen con `uni`), ni en la interfaz del editor.
- Estado: **verificado en Windows** (devanagari, tailandés, bengalí, línea mezclada). Android: verificado en un Galaxy S25 Ultra (2026-12-22): hindi, tailandés, bengalí y línea mezclada se ven igual que en Windows. Linux/macOS: compila y enlaza en el CI de plantillas (`tools/harfbuzz/build_posix.sh`) y el runtime arranca, sin comprobar cómo se dibuja el texto. Las cuatro plantillas de la release `v0.1.0` ya lo incluyen (2026-12-22).
