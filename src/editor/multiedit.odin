package editor

import "../engine"
import ks "../kscript"

// Inspector multi-edit: with several nodes selected the inspector shows the primary one; whatever the
// user changes there is copied to the others. Done by comparing the script-visible properties of the
// primary node before and after the panel runs, so every inspector widget works without extra code.
// Vec2/Vec3 properties copy only the components that changed (editing X does not reset Y elsewhere).

MULTI_PROPS :: [?]string{
	"visible", "while_paused", "locked", "position", "rotation", "scale", "z_index", "size", "color", "layer", "mask",
	"body", "shape", "mass", "friction", "bounce", "gravity_scale", "lock_rotation", "spin",
	"centered", "zoom", "tile_size", "hframes", "vframes", "frame", "fps", "playing", "loop", "animation", "play_speed", "blend", "bone",
	"font_size", "align", "radius", "height", "gravity", "max_slope", "deadzone",
}

Multi_Snap :: [len(MULTI_PROPS)]ks.Value

multi_snapshot :: proc(n: ^Node) -> (s: Multi_Snap) {
	for p, i in MULTI_PROPS {
		if v, ok := engine.node_get_prop(&n.native, p); ok { s[i] = v }
	}
	return
}

// Copies every property that differs from `before` to the other selected nodes. Returns how many nodes were touched.
multi_apply :: proc(n: ^Node, before: Multi_Snap) -> int {
	if len(sel_multi) < 2 { return 0 }
	after := multi_snapshot(n)
	touched := 0
	for p, i in MULTI_PROPS {
		if before[i] == nil || ks.values_equal(before[i], after[i]) { continue }
		for m in sel_multi {
			if m == n || m.freed { continue }
			v := after[i]
			if cur, ok := engine.node_get_prop(&m.native, p); ok {
				#partial switch a in after[i] {
				case ks.Vec2:
					b := before[i].(ks.Vec2); c, is2 := cur.(ks.Vec2)
					if is2 { if a.x != b.x { c.x = a.x }; if a.y != b.y { c.y = a.y }; v = c }
				case ks.Vec3:
					b := before[i].(ks.Vec3); c, is3 := cur.(ks.Vec3)
					if is3 { for k in 0 ..< 3 { if a[k] != b[k] { c[k] = a[k] } }; v = c }
				}
			} else { continue }
			if engine.node_set_prop(&m.native, p, v) { touched += 1 }
		}
	}
	if touched > 0 { mark_changed() }
	return touched
}
