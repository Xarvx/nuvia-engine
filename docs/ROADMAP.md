# Pendientes

Lista viva de lo que falta. Lo que ya está hecho se cuenta en la guía de cada cosa (`docs/`).

## Verlo en un equipo de verdad

Está hecho y probado con lo que hay a mano (docs/EXPORT.md, "Estado verificado"), pero todavía no se ha visto donde importa.

- **Un móvil**: un juego hecho para Android 16, el icono en dos capas, el botón Atrás, los menús con el dedo (`examples/menus`) y una pantalla de
  120 Hz con `max_fps = 0`. Y uno modesto: cuánto tarda cada imagen, y si con `antialias` bastan los bordes del 3D a media resolución.
- **Google Play**: subir un `.aab`.
- **Linux** instalado en un PC (hasta ahora, Ubuntu dentro de Windows) y **macOS** en un Mac, también su 3D con la GPU: hoy el editor usa allí el
  software por si acaso (docs/RENDER.md).
- **Aparatos**: un mando de verdad en los menús, unos auriculares que se enchufan a media partida, un teclado japonés o chino en el editor.

## Lo siguiente

**Las próximas plantillas**, cuando se junten bastantes cambios (las últimas son las de la 0.2.0). Con cada versión van las suyas: se sube `ENGINE_VERSION`
(docs/EXPORT.md, "Cómo está hecho").

## Ideas sin decidir

- Círculos y polígonos 2D con los bordes suaves, y modelos con colores por vértice.
- Que `Locale` escriba los números y las fechas como en cada país.
- Un medidor en el editor: qué nodos y qué funciones cuestan más.
- Juntar solas las imágenes pequeñas en láminas, para dibujar en menos veces. En un ordenador casi no se gana nada (`examples/lamplighter`, con 165 órdenes por
  imagen: 0,15 ms); antes hay que medirlo en un móvil modesto.
- Atajos de teclado que se puedan cambiar.
- Proyectos de partida además del vacío: plataformas, 3D, táctil.
- Un archivo con lo que ha dicho un juego publicado, para saber qué falló en el ordenador de otro.
