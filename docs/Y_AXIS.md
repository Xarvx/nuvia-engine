# Y axis (`y_axis`)

`project.nuvia`: `y_axis = down` (default, as always) or `y_axis = up`. Also in Project settings > Display > Y axis.

| | down | up |
|---|---|---|
| origin | top-left | bottom-left |
| +y | towards the bottom | towards the top |
| positive rotation | clockwise | counterclockwise |
| gravity | `(0, 980)` | `(0, -980)` |
| `Walker2D.velocity.y` going up | negative | positive |
| `Walker2D.jump(speed)` | up | up |
| `ColorRect` size | grows down from its position | grows **up** from its position |

Everything a script or scene file sees is in the chosen axis: `position`, `global_position`, `velocity`, `rotation`,
`Physics2D.gravity`, `Physics2D.raycast` (points, normal), `Input.mouse_position`/`mouse_delta`/`get_touch_position`,
`look_at`, `get_vector` (its third argument is "up", so up = +y), TileMap `world_to_map`/`map_to_local`.
Inside, the engine stays y-down (renderer, Box2D): the conversion happens at the boundary (`world_flip`, `dir_flip`,
`angle_flip` in `engine/node.odin`).

Notes
- Existing projects keep `down`; changing the setting does NOT rewrite scenes, so nodes appear mirrored: choose it when starting.
- `Camera2D` position is in the user's axis; the screen height used for the flip is `height` from `project.nuvia`.
- Verified: `examples/yup` (gravity, floor, jump, rendering), joints with limits and motors (`tests/solids3d_test.odin`) and the whole
  regression set in `down`. Not verified: touch controls and TileMap painting with `up`; the editor shows positions with the chosen axis
  but gizmo drag was only type-checked.
- TileMap rows still count downwards from the map origin.
