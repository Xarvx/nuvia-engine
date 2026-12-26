package engine

import "core:fmt"
import "core:slice"
import "core:strings"

// Scene serialisation (.nscn). Only properties that differ from the node defaults are written,
// so files stay small and diff-friendly. Format: see parse_scene in engine.odin.

scene_to_string :: proc(root: ^Node, allocator := context.allocator) -> string {
	sb := strings.builder_make(allocator)
	write_node(&sb, root, 0)
	return strings.to_string(sb)
}

save_scene :: proc(root: ^Node, path: string) -> bool {
	text := scene_to_string(root, context.temp_allocator)
	return write_file(fmt.tprintf("%s/%s", vfs.root, normalize_path(path)), transmute([]byte)text)
}

@(private)
write_node :: proc(sb: ^strings.Builder, n: ^Node, depth: int) {
	pad := strings.repeat("    ", depth, context.temp_allocator)
	pad2 := strings.repeat("    ", depth + 1, context.temp_allocator)
	fmt.sbprintf(sb, "%s[%s] %s\n", pad, NODE_KIND_NAMES[n.kind], n.name)

	def: Node
	node_init_defaults(&def, n.kind)

	prop :: proc(sb: ^strings.Builder, pad: string, key, value: string) {
		fmt.sbprintf(sb, "%s%s = %s\n", pad, key, value)
	}
	if n.script_path != "" { prop(sb, pad2, "script", quote(n.script_path)) }
	if len(n.script_vars) > 0 { // @export values
		keys := make([dynamic]string, context.temp_allocator)
		for k in n.script_vars { append(&keys, k) }
		slice.sort(keys[:])
		for k in keys { prop(sb, pad2, k, n.script_vars[k]) }
	}
	if !n.visible { prop(sb, pad2, "visible", "false") }
	if n.while_paused { prop(sb, pad2, "while_paused", "true") }
	if n.locked { prop(sb, pad2, "locked", "true") }
	if is_3d(n) {
		if n.bone != "" { prop(sb, pad2, "bone", quote(n.bone)) }
		if n.pos3 != def.pos3 { prop(sb, pad2, "position", vec3(n.pos3)) }
		if n.rot3 != def.rot3 { prop(sb, pad2, "rotation", vec3(n.rot3)) }
		if n.scale3 != def.scale3 { prop(sb, pad2, "scale", vec3(n.scale3)) }
	} else {
		if n.position != def.position { prop(sb, pad2, "position", vec(n.position)) }
		if n.rotation != def.rotation { prop(sb, pad2, "rotation", fmt.tprintf("%v", n.rotation)) }
		if n.scale != def.scale { prop(sb, pad2, "scale", vec(n.scale)) }
		if n.z_index != def.z_index { prop(sb, pad2, "z_index", fmt.tprintf("%d", n.z_index)) }
	}
	if has_layers(n) {
		if n.layer != def.layer { prop(sb, pad2, "layer", fmt.tprintf("%d", n.layer)) }
		if n.mask != def.mask { prop(sb, pad2, "mask", fmt.tprintf("%d", n.mask)) }
	}
	if (body2d_capable(n) || n.kind == .Zone2D) && n.outline != def.outline { prop(sb, pad2, "shape", quote(OUTLINE_NAMES[n.outline])) }
	if body2d_capable(n) && n.body != def.body {
		prop(sb, pad2, "body", quote(BODY_NAMES[n.body]))
		if n.mass != def.mass { prop(sb, pad2, "mass", fmt.tprintf("%v", n.mass)) }
		if n.friction != def.friction { prop(sb, pad2, "friction", fmt.tprintf("%v", n.friction)) }
		if n.bounce != def.bounce { prop(sb, pad2, "bounce", fmt.tprintf("%v", n.bounce)) }
		if n.gravity_scale != def.gravity_scale { prop(sb, pad2, "gravity_scale", fmt.tprintf("%v", n.gravity_scale)) }
		if n.lock_rotation { prop(sb, pad2, "lock_rotation", "true") }
	}
	#partial switch n.kind {
	case .Mesh3D:
		if n.shape != def.shape { prop(sb, pad2, "shape", quote(SHAPE_NAMES[n.shape])) }
		if n.model_path != "" { prop(sb, pad2, "model", quote(n.model_path)) }
		if !n.loop_anim { prop(sb, pad2, "loop", "false") }
		if n.play_speed != def.play_speed { prop(sb, pad2, "play_speed", fmt.tprintf("%v", n.play_speed)) }
		if n.blend != def.blend { prop(sb, pad2, "blend", fmt.tprintf("%v", n.blend)) }
		if n.animation != "" {
			prop(sb, pad2, "animation", quote(n.animation))
			if !n.playing { prop(sb, pad2, "playing", "false") }
		}
		for v in n.morph_values { if v.value != 0 { prop(sb, pad2, fmt.tprintf("morph.%s", v.name), fmt.tprintf("%v", v.value)) } }
		if n.size3 != def.size3 { prop(sb, pad2, "size", vec3(n.size3)) }
		if n.color != def.color { prop(sb, pad2, "color", quote(color_to_hex(n.color))) }
		if n.texture != nil { prop(sb, pad2, "texture", quote(n.texture.path)) }
		if n.glow != def.glow { prop(sb, pad2, "glow", fmt.tprintf("%v", n.glow)) }
		if n.texture_repeat != def.texture_repeat { prop(sb, pad2, "texture_repeat", vec(n.texture_repeat)) }
		if n.body != def.body { prop(sb, pad2, "body", quote(BODY_NAMES[n.body])) }
		if n.mass != def.mass { prop(sb, pad2, "mass", fmt.tprintf("%v", n.mass)) }
		if n.friction != def.friction { prop(sb, pad2, "friction", fmt.tprintf("%v", n.friction)) }
		if n.bounce != def.bounce { prop(sb, pad2, "bounce", fmt.tprintf("%v", n.bounce)) }
		if n.gravity_scale != def.gravity_scale { prop(sb, pad2, "gravity_scale", fmt.tprintf("%v", n.gravity_scale)) }
		if n.lock_rotation { prop(sb, pad2, "lock_rotation", "true") }
	case .Zone3D:
		if n.shape != def.shape { prop(sb, pad2, "shape", quote(SHAPE_NAMES[n.shape])) }
		if n.size3 != def.size3 { prop(sb, pad2, "size", vec3(n.size3)) }
	case .Walker2D, .Walker3D:
		if n.radius != def.radius { prop(sb, pad2, "radius", fmt.tprintf("%v", n.radius)) }
		if n.height != def.height { prop(sb, pad2, "height", fmt.tprintf("%v", n.height)) }
		if n.gravity != def.gravity { prop(sb, pad2, "gravity", fmt.tprintf("%v", n.gravity)) }
		if n.max_slope != def.max_slope { prop(sb, pad2, "max_slope", fmt.tprintf("%v", n.max_slope)) }
	case .Camera3D:
		if n.fov != def.fov { prop(sb, pad2, "fov", fmt.tprintf("%v", n.fov)) }
		if n.near_clip != def.near_clip { prop(sb, pad2, "near", fmt.tprintf("%v", n.near_clip)) }
		if n.far_clip != def.far_clip { prop(sb, pad2, "far", fmt.tprintf("%v", n.far_clip)) }
	case .Sun3D:
		if n.color != def.color { prop(sb, pad2, "color", quote(color_to_hex(n.color))) }
		if n.energy != def.energy { prop(sb, pad2, "energy", fmt.tprintf("%v", n.energy)) }
		if n.bands != def.bands { prop(sb, pad2, "bands", fmt.tprintf("%d", n.bands)) }
		if n.shadow != def.shadow { prop(sb, pad2, "shadow", fmt.tprintf("%v", n.shadow)) }
		if n.shadow_range != def.shadow_range { prop(sb, pad2, "shadow_range", fmt.tprintf("%v", n.shadow_range)) }
	case .Lamp3D:
		if n.color != def.color { prop(sb, pad2, "color", quote(color_to_hex(n.color))) }
		if n.energy != def.energy { prop(sb, pad2, "energy", fmt.tprintf("%v", n.energy)) }
		if n.radius != def.radius { prop(sb, pad2, "range", fmt.tprintf("%v", n.radius)) }
		if n.shadow != def.shadow { prop(sb, pad2, "shadow", fmt.tprintf("%v", n.shadow)) }
	case .Sky3D:
		if n.color != def.color { prop(sb, pad2, "top", quote(color_to_hex(n.color))) }
		if n.color2 != def.color2 { prop(sb, pad2, "bottom", quote(color_to_hex(n.color2))) }
		if n.energy != def.energy { prop(sb, pad2, "ambient", fmt.tprintf("%v", n.energy)) }
		if n.fog != def.fog { prop(sb, pad2, "fog", fmt.tprintf("%v", n.fog)) }
	case .ColorRect:
		if n.size != def.size { prop(sb, pad2, "size", vec(n.size)) }
		if n.color != def.color { prop(sb, pad2, "color", quote(color_to_hex(n.color))) }
	case .Sprite2D:
		if n.texture != nil { prop(sb, pad2, "texture", quote(n.texture.path)) }
		if n.size != def.size { prop(sb, pad2, "size", vec(n.size)) }
		if !n.centered { prop(sb, pad2, "centered", "false") }
		if n.color != def.color { prop(sb, pad2, "modulate", quote(color_to_hex(n.color))) }
	case .TileMap:
		// order matters on load: tileset, tile size, solids, then the cells
		if n.texture != nil { prop(sb, pad2, "texture", quote(n.texture.path)) }
		if n.tile_size != def.tile_size { prop(sb, pad2, "tile_size", vec(n.tile_size)) }
		if n.solid_tiles != "" { prop(sb, pad2, "solid_tiles", quote(n.solid_tiles)) }
		if n.color != def.color { prop(sb, pad2, "modulate", quote(color_to_hex(n.color))) }
		if text, off := tm_serialize(n); text != "" {
			if off != {} { prop(sb, pad2, "map_offset", vec({f32(off.x), f32(off.y)})) }
			prop(sb, pad2, "map", quote(text))
		}
	case .AnimatedSprite2D:
		// order matters on load: the sheet layout first, then animations, then the selection
		if n.texture != nil { prop(sb, pad2, "texture", quote(n.texture.path)) }
		if n.hframes != def.hframes { prop(sb, pad2, "hframes", fmt.tprintf("%d", n.hframes)) }
		if n.vframes != def.vframes { prop(sb, pad2, "vframes", fmt.tprintf("%d", n.vframes)) }
		if n.size != def.size { prop(sb, pad2, "size", vec(n.size)) }
		if !n.centered { prop(sb, pad2, "centered", "false") }
		if n.color != def.color { prop(sb, pad2, "modulate", quote(color_to_hex(n.color))) }
		if n.fps != def.fps { prop(sb, pad2, "fps", fmt.tprintf("%v", n.fps)) }
		if !n.loop_anim { prop(sb, pad2, "loop", "false") }
		if n.animations != "" { prop(sb, pad2, "animations", quote(n.animations)) }
		if n.animation != "" {
			prop(sb, pad2, "animation", quote(n.animation))
			if !n.playing { prop(sb, pad2, "playing", "false") }
		} else if n.frame != 0 { prop(sb, pad2, "frame", fmt.tprintf("%d", n.frame)) }
	case .TouchButton:
		if n.size != def.size { prop(sb, pad2, "size", vec(n.size)) }
		if n.text != "" { prop(sb, pad2, "text", quote(n.text)) }
		if n.no_translate { prop(sb, pad2, "translate", "false") }
		if n.action != "" { prop(sb, pad2, "action", quote(n.action)) }
		if n.font_path != "" { prop(sb, pad2, "font", quote(n.font_path)) }
		if n.font_size != def.font_size { prop(sb, pad2, "font_size", fmt.tprintf("%d", n.font_size)) }
		if n.color != def.color { prop(sb, pad2, "color", quote(color_to_hex(n.color))) }
	case .Joystick:
		if n.radius != def.radius { prop(sb, pad2, "radius", fmt.tprintf("%v", n.radius)) }
		if n.deadzone != def.deadzone { prop(sb, pad2, "deadzone", fmt.tprintf("%v", n.deadzone)) }
		if n.action != def.action { prop(sb, pad2, "action", quote(n.action)) }
		if n.color != def.color { prop(sb, pad2, "color", quote(color_to_hex(n.color))) }
	case .Joint2D, .Joint3D:
		j, dj := &n.joint, &def.joint
		if j.type != dj.type { prop(sb, pad2, "type", quote(JOINT_NAMES[j.type])) }
		if j.a != "" { prop(sb, pad2, "a", quote(j.a)) }
		if j.b != "" { prop(sb, pad2, "b", quote(j.b)) }
		if j.collide { prop(sb, pad2, "collide", "true") }
		if j.limit != dj.limit { prop(sb, pad2, "limit", vec(j.limit)) }
		if j.motor_speed != dj.motor_speed { prop(sb, pad2, "motor_speed", fmt.tprintf("%v", j.motor_speed)) }
		if j.motor_force != dj.motor_force { prop(sb, pad2, "motor_force", fmt.tprintf("%v", j.motor_force)) }
		if j.length != dj.length { prop(sb, pad2, "length", fmt.tprintf("%v", j.length)) }
		if j.hertz != dj.hertz { prop(sb, pad2, "hertz", fmt.tprintf("%v", j.hertz)) }
		if j.damping != dj.damping { prop(sb, pad2, "damping", fmt.tprintf("%v", j.damping)) }
		if j.break_force != dj.break_force { prop(sb, pad2, "break_force", fmt.tprintf("%v", j.break_force)) }
	case .Shape2D, .Zone2D:
		if n.size != def.size { prop(sb, pad2, "size", vec(n.size)) }
		if len(n.points) > 0 {
			list := strings.builder_make(context.temp_allocator)
			for p, i in n.points { fmt.sbprintf(&list, "%s%s", i > 0 ? ", " : "", vec(p)) }
			prop(sb, pad2, "points", fmt.tprintf("[%s]", strings.to_string(list)))
		}
		if n.kind == .Shape2D && n.color != def.color { prop(sb, pad2, "color", quote(color_to_hex(n.color))) }
	case .Camera2D:
		if n.zoom != def.zoom { prop(sb, pad2, "zoom", fmt.tprintf("%v", n.zoom)) }
	case .Label:
		if n.text != "" { prop(sb, pad2, "text", quote(n.text)) }
		if n.no_translate { prop(sb, pad2, "translate", "false") }
		if n.font_path != "" { prop(sb, pad2, "font", quote(n.font_path)) }
		if n.font_size != def.font_size { prop(sb, pad2, "font_size", fmt.tprintf("%d", n.font_size)) }
		if n.align != def.align { prop(sb, pad2, "align", quote(ALIGN_NAMES[n.align])) }
		if n.size != def.size { prop(sb, pad2, "size", vec(n.size)) }
		if n.color != def.color { prop(sb, pad2, "color", quote(color_to_hex(n.color))) }
	}
	for c in n.children { write_node(sb, c, depth + 1) }
}

@(private)
vec3 :: proc(v: Vec3) -> string { return fmt.tprintf("Vec3(%v, %v, %v)", v.x, v.y, v.z) }

@(private)
vec :: proc(v: Vec2) -> string { return fmt.tprintf("Vec2(%v, %v)", v.x, v.y) }

@(private)
quote :: proc(s: string) -> string {
	sb := strings.builder_make(context.temp_allocator)
	strings.write_byte(&sb, '"')
	for c in transmute([]byte)s {
		switch c {
		case '"':  strings.write_string(&sb, "\\\"")
		case '\\': strings.write_string(&sb, "\\\\")
		case '\n': strings.write_string(&sb, "\\n")
		case '\t': strings.write_string(&sb, "\\t")
		case: strings.write_byte(&sb, c)
		}
	}
	strings.write_byte(&sb, '"')
	return strings.to_string(sb)
}

color_to_hex :: proc(c: Color) -> string {
	b :: proc(f: f32) -> int { return int(clamp(f, 0, 1) * 255 + 0.5) }
	if c.a >= 1 { return fmt.tprintf("#%02x%02x%02x", b(c.r), b(c.g), b(c.b)) }
	return fmt.tprintf("#%02x%02x%02x%02x", b(c.r), b(c.g), b(c.b), b(c.a))
}

// Serialises just one subtree (used for duplicate).
node_to_string :: proc(n: ^Node) -> string {
	sb := strings.builder_make(context.temp_allocator)
	write_node(&sb, n, 0)
	return strings.to_string(sb)
}

save_project :: proc(p: Project) -> bool {
	sb := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&sb, "name = \"%s\"\nmain_scene = \"%s\"\nwidth = %d\nheight = %d\n", p.name, p.main_scene, p.width, p.height)
	if p.icon != "" { fmt.sbprintf(&sb, "icon = \"%s\"\n", p.icon) }
	if p.package_name != "" { fmt.sbprintf(&sb, "package = \"%s\"\n", p.package_name) }
	if p.orientation != "" { fmt.sbprintf(&sb, "orientation = \"%s\"\n", p.orientation) }
	fmt.sbprintf(&sb, "version = \"%s\"\nversion_code = %d\n", p.version == "" ? "1.0" : p.version, max(p.version_code, 1))
	if p.gravity != 980 { fmt.sbprintf(&sb, "gravity = %.2f\n", p.gravity) }
	fmt.sbprintf(&sb, "render_scale = %.2f\n", p.render_scale)
	if p.renderer != "" { fmt.sbprintf(&sb, "renderer = \"%s\"\n", p.renderer) }
	if p.translations != "" { fmt.sbprintf(&sb, "translations = \"%s\"\n", p.translations) }
	if p.locale != "" { fmt.sbprintf(&sb, "locale = \"%s\"\n", p.locale) }
	if len(p.font_fallback) > 0 { fmt.sbprintf(&sb, "font_fallback = \"%s\"\n", strings.join(p.font_fallback, ", ", context.temp_allocator)) }
	for code, f in p.font_lang { fmt.sbprintf(&sb, "font.%s = \"%s\"\n", code, f) }
	for code, l in p.fallback_lang { fmt.sbprintf(&sb, "font_fallback.%s = \"%s\"\n", code, strings.join(l, ", ", context.temp_allocator)) }
	if p.fallback_locale != "" { fmt.sbprintf(&sb, "fallback_locale = \"%s\"\n", p.fallback_locale) }
	if p.no_antialias { fmt.sbprintf(&sb, "antialias = false\n") }
	fmt.sbprintf(&sb, "max_fps = %d\n", p.max_fps)
	for def in p.inputs { fmt.sbprintf(&sb, "input.%s = %s\n", def.name, strings.join(def.keys, ", ", context.temp_allocator)) }
	for nm, i in p.layer_names { if nm != "" { fmt.sbprintf(&sb, "layer.%d = \"%s\"\n", i + 1, nm) } }
	for a in p.autoloads { fmt.sbprintf(&sb, "autoload.%s = %s\n", a.name, a.path) }
	if p.y_up { fmt.sbprintf(&sb, "y_axis = up\n") }
	if p.konsole != "" { fmt.sbprintf(&sb, "konsole = %s\n", p.konsole) }
	if p.konsole_key != "" { fmt.sbprintf(&sb, "konsole_key = \"%s\"\n", p.konsole_key) }
	if p.konsole_pass != "" { fmt.sbprintf(&sb, "konsole_pass = \"%s\"\n", p.konsole_pass) }
	fmt.sbprintf(&sb, "format = %d\n", PROJECT_FORMAT)
	return write_file(fmt.tprintf("%s/project.nuvia", vfs.root), transmute([]byte)strings.to_string(sb))
}
