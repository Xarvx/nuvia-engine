# La identidad de Nuvia

Nuvia se inspiró en el flujo de motores como Godot (nodos, escenas, señales), pero no quiere ser su clon en otro
lenguaje. Estas reglas guían todo lo que se añade a partir de ahora. Lo que ya existe no se
renombra sin motivo; la excepción fue la física 2D, que adoptó el modelo y los nombres de la 3D.

## Tono: un compañero técnico y amable
- Hablamos claro y cálido, sin jerga innecesaria ni solemnidad. Precisión sí, pedantería no.
- Un error dice **qué pasó** y **qué probar** ("'mover' recibe 1 o 2 argumentos pero le diste 3 → llámala como mover(dir, cantidad)").
- La documentación va con ejemplo ejecutable. Si no se puede probar en 30 segundos, falta un ejemplo.

## Nombres: cortos y por lo que hacen
- Verbos y sustantivos de uso diario: `Flux` (líneas de tiempo), `orbit`, `forward`, `Sky3D`, `Sun3D`, `bands`.
- Si el nombre "de siempre" es claro, se queda (`Vec3`, `Camera3D`, `position`). Si podemos decirlo mejor, lo decimos mejor.
- Nada de palabras inventadas, siglas oscuras ni nombres solo para diferenciarse.
- **2D y 3D se llaman igual**: si algo existe en los dos mundos comparte nombre y forma de uso (`Walker2D`/`Walker3D`, `Zone2D`/`Zone3D`).
- Las unidades son humanas: **los ángulos van en grados**, en 2D y en 3D. Sólo `sin`, `cos`, `tan` y `atan2` usan radianes, como en
  cualquier calculadora de programador; `deg_to_rad` y `rad_to_deg` convierten.

## Aspecto: suave por defecto
- 3D: render por software de baja resolución (0.5x por defecto) con cielo en degradado, luz de hemisferio, niebla hacia el
  horizonte y bandas "toon" opcionales. Se ve igual en Windows, Linux, macOS y Android.
- Editor: tema oscuro, tipografía IBM Plex, iconos propios, menús agrupados, tarjetas de ayuda al pasar el ratón.

## Principios de diseño
1. **Portable primero**: si no funciona en las cuatro plataformas, no es de primera clase.
2. **Pequeño y completo**: una cosa chica bien hecha antes que cinco a medias.
3. **Se ve rápido**: cada novedad debe poder verse en pantalla con un ejemplo en `examples/`.
4. **Nada de magia oculta**: las propiedades se llaman como se leen (`camera.fov`, `sun.bands`).
