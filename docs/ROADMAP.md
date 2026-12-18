# Pendientes

Lista viva de lo que queremos hacer, en orden aproximado.

1. **Anti-aliasing en 3D**: los dientes de sierra del rasterizador se notan de lejos (hoy va a media resolución con filtro suave).
   Ideas: suavizado de bordes en el rasterizador (cobertura/MSAA por muestras), supermuestreo selectivo o FXAA sobre el framebuffer 3D.
2. **Física 2D con Box2D**: sustituir las colisiones AABB propias (`engine/physics.odin`) por Box2D, envuelto como se hizo con
   Jolt (bindings mínimos en `engine/`, librerías precompiladas en `third_party/`, `Physics2D` con la API de Nuvia).
   Hay que conservar la API actual de scripts (`CharacterBody2D`, `Area2D`, `body_entered`) y los ejemplos.
3. Compilar Jolt para Linux y macOS (CI) y verificar la física 3D en Android.
4. Física 3D: `touched` en Walker3D, juntas, formas de malla.
5. 3D: luces puntuales, sombras, texturas y mallas importadas, gizmos de mover/rotar en el editor 3D.
