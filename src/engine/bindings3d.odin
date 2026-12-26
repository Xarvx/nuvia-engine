package engine

import "core:math"
import ks "../kscript"

// KScript view of the 3D nodes. Angles are degrees. `forward` is where the node looks (-Z), `up` is +Y.

vec3_of :: proc(v: ks.Value) -> (Vec3, bool) {
	if x, ok := v.(ks.Vec3); ok { return Vec3(x), true }
	return {}, false
}

node3d_get_prop :: proc(n: ^Node, name: string) -> (ks.Value, bool) {
	if n.kind == .Joint3D { if v, ok := joint_get_prop(n, name); ok { return v, true } }
	switch name {
	case "layer": return i64(n.layer), true
	case "mask": return i64(n.mask), true
	case "bone": return n.bone, true
	case "position": return ks.Vec3(n.pos3), true
	case "global_position": return ks.Vec3(mat_col(node_global_matrix3(n), 3)), true
	case "rotation": return ks.Vec3(n.rot3), true
	case "scale": return ks.Vec3(n.scale3), true
	case "forward": return ks.Vec3(-vnorm(mat_col(node_global_matrix3(n), 2))), true
	case "right": return ks.Vec3(vnorm(mat_col(node_global_matrix3(n), 0))), true
	case "up": return ks.Vec3(vnorm(mat_col(node_global_matrix3(n), 1))), true
	case "touched", "untouched", "body_entered", "body_exited":
		first, second := "touched", "untouched"
		if n.kind == .Zone3D { first, second = "body_entered", "body_exited" } else if n.kind != .Mesh3D && n.kind != .Walker3D { return nil, false }
		if name != first && name != second { return nil, false }
		if n.sig_entered == nil { n.sig_entered, n.sig_exited = ks.new_signal(first), ks.new_signal(second) }
		return name == first ? n.sig_entered : n.sig_exited, true
	}
	#partial switch n.kind {
	case .Mesh3D:
		if v, ok := mesh_anim_get(n, name); ok { return v, true }
		switch name {
		case "size": return ks.Vec3(n.size3), true
		case "shape": return SHAPE_NAMES[n.shape], true
		case "model": return n.model_path, true
		case "texture": return n.texture != nil ? n.texture.path : "", true
		case "texture_repeat": return n.texture_repeat, true
		case "glow": return f64(n.glow), true
		case "color": return color_value(n.color), true
		case "body": return BODY_NAMES[n.body], true
		case "mass": return f64(n.mass), true
		case "friction": return f64(n.friction), true
		case "bounce": return f64(n.bounce), true
		case "gravity_scale": return f64(n.gravity_scale), true
		case "velocity": return ks.Vec3(physics3d_get_velocity(n)), true
		case "spin": return ks.Vec3(physics3d_get_spin(n)), true
		case "lock_rotation": return n.lock_rotation, true
		}
	case .Zone3D:
		switch name {
		case "size": return ks.Vec3(n.size3), true
		case "shape": return SHAPE_NAMES[n.shape], true
		}
	case .Walker3D:
		switch name {
		case "velocity": return ks.Vec3(n.vel3), true
		case "on_floor": return n.on_floor, true
		case "on_wall": return n.on_wall, true
		case "on_ceiling": return n.on_ceiling, true
		case "radius": return f64(n.radius), true
		case "height": return f64(n.height), true
		case "gravity": return f64(n.gravity), true
		case "max_slope": return f64(n.max_slope), true
		}
	case .Camera3D:
		switch name {
		case "fov": return f64(n.fov), true
		case "near": return f64(n.near_clip), true
		case "far": return f64(n.far_clip), true
		}
	case .Sun3D:
		switch name {
		case "color": return color_value(n.color), true
		case "energy": return f64(n.energy), true
		case "bands": return i64(n.bands), true
		case "shadow": return f64(n.shadow), true
		case "shadow_range": return f64(n.shadow_range), true
		}
	case .Lamp3D:
		switch name {
		case "color": return color_value(n.color), true
		case "energy": return f64(n.energy), true
		case "range": return f64(n.radius), true
		case "shadow": return f64(n.shadow), true
		}
	case .Sky3D:
		switch name {
		case "top", "color": return color_value(n.color), true
		case "bottom": return color_value(n.color2), true
		case "ambient": return f64(n.energy), true
		case "fog": return f64(n.fog), true
		}
	}
	return nil, false
}

node3d_set_prop :: proc(n: ^Node, name: string, v: ks.Value) -> bool {
	if n.kind == .Joint3D && joint_set_prop(n, name, v) { return true }
	switch name {
	case "layer": if m, ok := layers_of(v); ok { n.layer = m; return true }
	case "mask": if m, ok := layers_of(v); ok { n.mask = m; return true }
	case "bone": if s, ok := v.(string); ok { node_set_bone(n, s); return true }
	case "position": if p, ok := vec3_of(v); ok { n.pos3 = p; return true }
	case "global_position":
		if p, ok := vec3_of(v); ok {
			if pg, held := node_parent_matrix3(n); held {
				inv := linalg_inverse(pg)
				n.pos3 = Vec3{inv[0, 0] * p.x + inv[0, 1] * p.y + inv[0, 2] * p.z + inv[0, 3], inv[1, 0] * p.x + inv[1, 1] * p.y + inv[1, 2] * p.z + inv[1, 3], inv[2, 0] * p.x + inv[2, 1] * p.y + inv[2, 2] * p.z + inv[2, 3]}
			} else { n.pos3 = p }
			return true
		}
	case "rotation": if p, ok := vec3_of(v); ok { n.rot3 = p; return true }
	case "scale": if p, ok := vec3_of(v); ok { n.scale3 = p; return true }
	}
	#partial switch n.kind {
	case .Mesh3D:
		if mesh_anim_set(n, name, v) { return true }
		switch name {
		case "size": if p, ok := vec3_of(v); ok { n.size3 = p; return true }
		case "shape":
			if s, ok := v.(string); ok { for nm, sh in SHAPE_NAMES { if nm == s { n.shape = sh; return true } } }
		case "model": if s, ok := v.(string); ok { return mesh_set_model(n, s) }
		case "texture":
			if s, ok := v.(string); ok {
				if s == "" { n.texture = nil; return true }
				n.texture = load_texture(s)
				return n.texture != nil
			}
		case "glow": if f, ok := ks.to_f64(v); ok && f >= 0 { n.glow = f32(f); return true }
		case "texture_repeat":
			if p, ok := v.(ks.Vec2); ok { n.texture_repeat = p; return true }
			if f, ok := ks.to_f64(v); ok { n.texture_repeat = {f32(f), f32(f)}; return true }
		case "color": if c, ok := color_of(v); ok { n.color = c; return true }
		case "body":
			if s, ok := v.(string); ok { for nm, m in BODY_NAMES { if nm == s { n.body = m; return true } } }
		case "mass": if f, ok := ks.to_f64(v); ok && f > 0 { n.mass = f32(f); return true }
		case "friction": if f, ok := ks.to_f64(v); ok && f >= 0 { n.friction = f32(f); return true }
		case "bounce": if f, ok := ks.to_f64(v); ok && f >= 0 { n.bounce = f32(min(f, 1)); return true }
		case "gravity_scale": if f, ok := ks.to_f64(v); ok { n.gravity_scale = f32(f); return true }
		case "velocity": if p, ok := vec3_of(v); ok { physics3d_set_velocity(n, p); return true }
		case "spin": if p, ok := vec3_of(v); ok { physics3d_set_spin(n, p); return true }
		case "lock_rotation": if b, ok := v.(bool); ok { n.lock_rotation = b; return true }
		}
	case .Zone3D:
		switch name {
		case "size": if p, ok := vec3_of(v); ok { n.size3 = p; return true }
		case "shape":
			if s, ok := v.(string); ok { for nm, sh in SHAPE_NAMES { if nm == s { n.shape = sh; return true } } }
		}
	case .Walker3D:
		switch name {
		case "velocity": if p, ok := vec3_of(v); ok { n.vel3 = p; return true }
		case "radius": if f, ok := ks.to_f64(v); ok && f > 0.02 { n.radius = f32(f); return true }
		case "height": if f, ok := ks.to_f64(v); ok && f > 0.1 { n.height = f32(f); return true }
		case "gravity": if f, ok := ks.to_f64(v); ok { n.gravity = f32(f); return true }
		case "max_slope": if f, ok := ks.to_f64(v); ok && f > 0 && f < 89 { n.max_slope = f32(f); return true }
		}
	case .Camera3D:
		switch name {
		case "fov": if f, ok := ks.to_f64(v); ok && f > 1 && f < 179 { n.fov = f32(f); return true }
		case "near": if f, ok := ks.to_f64(v); ok && f > 0 { n.near_clip = f32(f); return true }
		case "far": if f, ok := ks.to_f64(v); ok && f > 0 { n.far_clip = f32(f); return true }
		}
	case .Sun3D:
		switch name {
		case "color": if c, ok := color_of(v); ok { n.color = c; return true }
		case "energy": if f, ok := ks.to_f64(v); ok && f >= 0 { n.energy = f32(f); return true }
		case "bands": if i, ok := v.(i64); ok && i >= 0 && i <= 16 { n.bands = int(i); return true }
		case "shadow": if f, ok := ks.to_f64(v); ok && f >= 0 && f <= 1 { n.shadow = f32(f); return true }
		case "shadow_range": if f, ok := ks.to_f64(v); ok && f >= 0 { n.shadow_range = f32(f); return true }
		}
	case .Lamp3D:
		switch name {
		case "color": if c, ok := color_of(v); ok { n.color = c; return true }
		case "energy": if f, ok := ks.to_f64(v); ok && f >= 0 { n.energy = f32(f); return true }
		case "range": if f, ok := ks.to_f64(v); ok && f >= 0 { n.radius = f32(f); return true }
		case "shadow": if f, ok := ks.to_f64(v); ok && f >= 0 && f <= 1 { n.shadow = f32(f); return true }
		}
	case .Sky3D:
		switch name {
		case "top", "color": if c, ok := color_of(v); ok { n.color = c; return true }
		case "bottom": if c, ok := color_of(v); ok { n.color2 = c; return true }
		case "ambient": if f, ok := ks.to_f64(v); ok && f >= 0 { n.energy = f32(f); return true }
		case "fog": if f, ok := ks.to_f64(v); ok && f >= 0 { n.fog = f32(f); return true }
		}
	}
	return false
}

node3d_call :: proc(it: ^ks.Interp, n: ^Node, name: string, args: []ks.Value) -> (ks.Value, bool) {
	if n.kind == .Mesh3D { if v, ok := mesh_anim_call(it, n, name, args); ok { return v, true } }
	switch name {
	case "translate": // move in world axes; use translate_local to move along the node's own axes
		if len(args) == 1 { if p, ok := vec3_of(args[0]); ok { n.pos3 += p; return nil, true } }
	case "translate_local":
		if len(args) == 1 {
			if p, ok := vec3_of(args[0]); ok {
				m := rot_matrix(n.rot3)
				n.pos3 += mat_col(m, 0) * p.x + mat_col(m, 1) * p.y + mat_col(m, 2) * p.z
				return nil, true
			}
		}
	case "rotate": // add degrees
		if len(args) == 1 { if p, ok := vec3_of(args[0]); ok { n.rot3 += p; return nil, true } }
	case "overlapping": // Zone3D: array of the bodies inside right now
		if len(args) == 0 && n.kind == .Zone3D {
			a := ks.new_array()
			for b in n.prev_overlaps { if !b.freed { append(&a.items, node_value(b)) } }
			return a, true
		}
	case "push": // push(impulse): kick a dynamic body (mass * velocity change)
		if len(args) == 1 && n.kind == .Mesh3D { if p, ok := vec3_of(args[0]); ok { physics3d_push(n, p); return nil, true } }
	case "jump": // Walker3D: jump(speed), only works while standing on something. Returns whether it jumped.
		if len(args) == 1 && n.kind == .Walker3D {
			if f, ok := ks.to_f64(args[0]); ok {
				if n.on_floor { n.vel3.y = f32(f); n.on_floor = false; return true, true }
				return false, true
			}
		}
	case "look_at": // look_at(target) or look_at(target, up)
		if len(args) >= 1 {
			if p, ok := vec3_of(args[0]); ok {
				up := Vec3{0, 1, 0}
				if len(args) > 1 { up = vec3_of(args[1]) or_else up }
				from := mat_col(node_global_matrix3(n), 3)
				n.rot3 = look_rotation(from, p, up)
				return nil, true
			}
		}
	case "orbit": // orbit(target, yaw, pitch, distance): sit around `target` and look at it. Handy for cameras.
		if len(args) == 4 {
			t, ok1 := vec3_of(args[0])
			yaw, ok2 := ks.to_f64(args[1]); pitch, ok3 := ks.to_f64(args[2]); dist, ok4 := ks.to_f64(args[3])
			if ok1 && ok2 && ok3 && ok4 {
				y, p := f32(yaw) * DEG, clamp(f32(pitch), -89, 89) * DEG
				n.pos3 = t + Vec3{math.sin(y) * math.cos(p), math.sin(p), math.cos(y) * math.cos(p)} * f32(max(dist, 0.01))
				n.rot3 = look_rotation(n.pos3, t, {0, 1, 0})
				return nil, true
			}
		}
	}
	return nil, false
}

// General 4x4 inverse (only needed for global_position assignment under a transformed parent).
linalg_inverse :: proc(m: Mat4) -> Mat4 {
	// affine inverse: M = [A t; 0 1]  ->  [A^-1  -A^-1 t]
	a := [3][3]f32{{m[0, 0], m[0, 1], m[0, 2]}, {m[1, 0], m[1, 1], m[1, 2]}, {m[2, 0], m[2, 1], m[2, 2]}}
	det := a[0][0] * (a[1][1] * a[2][2] - a[1][2] * a[2][1]) - a[0][1] * (a[1][0] * a[2][2] - a[1][2] * a[2][0]) + a[0][2] * (a[1][0] * a[2][1] - a[1][1] * a[2][0])
	if abs(det) < 1e-12 { return Mat4(1) }
	id := 1 / det
	r: Mat4
	r[0, 0] = (a[1][1] * a[2][2] - a[1][2] * a[2][1]) * id
	r[0, 1] = (a[0][2] * a[2][1] - a[0][1] * a[2][2]) * id
	r[0, 2] = (a[0][1] * a[1][2] - a[0][2] * a[1][1]) * id
	r[1, 0] = (a[1][2] * a[2][0] - a[1][0] * a[2][2]) * id
	r[1, 1] = (a[0][0] * a[2][2] - a[0][2] * a[2][0]) * id
	r[1, 2] = (a[0][2] * a[1][0] - a[0][0] * a[1][2]) * id
	r[2, 0] = (a[1][0] * a[2][1] - a[1][1] * a[2][0]) * id
	r[2, 1] = (a[0][1] * a[2][0] - a[0][0] * a[2][1]) * id
	r[2, 2] = (a[0][0] * a[1][1] - a[0][1] * a[1][0]) * id
	for i in 0 ..< 3 { r[i, 3] = -(r[i, 0] * m[0, 3] + r[i, 1] * m[1, 3] + r[i, 2] * m[2, 3]) }
	r[3, 3] = 1
	return r
}

