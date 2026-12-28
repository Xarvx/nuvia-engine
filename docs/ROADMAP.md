# Pendientes

Lista viva de lo que falta. Lo que ya está hecho se cuenta en la guía de cada cosa (`docs/`).

## Verlo en un equipo de verdad

Está hecho y probado con lo que hay a mano (docs/EXPORT.md, "Estado verificado"), pero todavía no se ha visto donde importa.

- **Un móvil**: un juego hecho para Android 16, el icono en dos capas, el botón Atrás, los menús con el dedo (`examples/menus`) y una pantalla de
  120 Hz con `max_fps = 0`. Y uno modesto: cuánto tarda cada imagen, y si con `antialias` bastan los bordes del 3D a media resolución.
- **Google Play**: subir un `.aab`.
- **Linux** instalado en un PC (hasta ahora, Ubuntu dentro de Windows) y **macOS** en un Mac.
- **Aparatos**: un mando de verdad en los menús, unos auriculares que se enchufan a media partida, un teclado japonés o chino en el editor.

## Lo siguiente

1. **Las próximas plantillas**, cuando se junten bastantes cambios. Antes hay que subir `ENGINE_VERSION`: un Nuvia anterior no sabe exportar con ellas
   (docs/EXPORT.md, "Cómo está hecho").
2. **3D con la GPU** en la vista 3D del editor y en macOS, que hoy van por software (docs/RENDER.md).
3. **El editor**: soltar archivos desde el explorador del sistema, ver en pequeño las imágenes y oír los sonidos en la lista de archivos, saber quién usa un
   archivo, y cambiar el nombre de una función o una variable en todos los sitios.

## Ideas sin decidir

- Un nodo de **partículas** (humo, chispas, polvo), en 2D y en 3D.
- Círculos y polígonos 2D con los bordes suaves, y modelos con colores por vértice.
- Que `Locale` escriba los números y las fechas como en cada país.
- Un medidor en el editor: qué nodos y qué funciones cuestan más.
- Atajos de teclado que se puedan cambiar.
- Proyectos de partida además del vacío: plataformas, 3D, táctil.
- Un archivo con lo que ha dicho un juego publicado, para saber qué falló en el ordenador de otro.
