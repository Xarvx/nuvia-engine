# Pendientes

Lista viva de lo que queremos hacer, en orden aproximado.

1. **Anti-aliasing en 3D**: hecho un primer paso (filtro tipo FXAA con bordes por color y profundidad, `antialias` en project.nuvia).
   Pendiente evaluar en móviles (¿suficiente a media resolución?) y, si no, cobertura analítica de bordes o supermuestreo selectivo.
2. **Física 2D con Box2D**: hecho el primer paso (`engine/physics2d.odin`: cuerpos `body`, tiles y estáticos, señales `touched`,
   `Physics2D.raycast`; ver docs/PHYSICS.md). Mismo modelo que en 3D: `Shape2D`, `Walker2D`, `Zone2D`. Juntas hechas (`Joint2D`: pin, spring, rope, slider,
   weld, wheel; `examples/joints`). Capas y máscaras hechas (`layer`/`mask`, con nombres). Formas círculo/polígono (`examples/shapes2d`) y juntas que se rompen
   (`break_force`) hechas. Falta: verificarlo en Android, Linux y macOS.
3. Jolt en Linux/macOS: hecho en CI (plantillas con Physics3D y smoke test). Física 3D verificada en un móvil Android de gama alta. Linux: verificada en Ubuntu dentro de WSL2. Falta un PC con Linux instalado y un Mac.
4. Física 3D: misma cobertura que en 2D, hecha (capas, `spin`, `on_wall`, `touched` en Walker3D, `Joint3D`; `examples/joints3d`). Modelos con colisión propia: hecho.
5. 3D: hechas las luces puntuales (`Lamp3D`) y las sombras del sol y de las lámparas (`examples/lamps3d`). Modelos `.glb`/`.gltf`/`.obj` y texturas (`examples/models3d`), y render por software en varios núcleos. Animaciones de modelos y nodos que siguen a un hueso (`bone`, `examples/animation3d`), y deformaciones o *shape keys* (`morphs`, `examples/face3d`). Luz propia (`glow`). Mover, girar y escalar en el editor 3D: hecho.
6. Un juego entero: `examples/sparks` (3D, menú, nivel, partida guardada y final). De él salieron `Save`, `Game.paused` y las plataformas que llevan al personaje. Lo que echó en falta ya está: las escenas dentro de escenas y lo que se queda fijo en la pantalla (`docs/SCENES.md`), el tono y el sitio de los sonidos (`docs/AUDIO.md`), las imágenes en los controles y el nodo `Menu` (`docs/INPUT.md`, `examples/menus`). Falta probar los menús con un mando de verdad y con el dedo.
7. Exportar: hecho el `.aab` que pide Google Play, firmado con la clave de cada uno (`--aab`, `--key`), y lo de dejar archivos fuera del juego (`export_skip`). Falta subir uno de
   verdad a Google Play y probar en un móvil un juego hecho para Android 16. Al publicar las próximas plantillas hay que subir `ENGINE_VERSION`: un Nuvia de antes no sabe
   exportar con ellas (docs/EXPORT.md, "Cómo está hecho").
8. Pantallas de más de 60 Hz: hecho. Lo que mueve la física se ve de camino entre dos pasos (`engine/between.odin`, docs/PHYSICS.md). Falta verlo en un móvil de 120 Hz con `max_fps = 0`.
