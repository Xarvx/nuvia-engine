package engine

// The seam between the scene tree and the 3D renderers.
//
// A renderer never walks the node tree: each frame `extract_render_scene` reduces the tree to a plain description
// (camera, light, sky, list of mesh instances), and that is what is drawn: by the processor (raster3d.odin) or by the graphics
// card (render_gl.odin). See docs/RENDER.md.

Lighting :: struct {
	sun_dir:   Vec3,  // direction TOWARDS the sun
	sun_col:   Vec3,
	sky_top, sky_bottom: Vec3,
	ambient:   f32,
	fog:       f32,
	bands:     int,
	shadow, shadow_range: f32, // light3d.odin; 0 = no shadows
}

Render_Camera :: struct {
	world: Mat4, // camera-to-world (column 3 = position, columns 0..2 = right, up, back)
	fov:   f32,  // vertical, degrees
	near, far: f32,
}

Render_Mesh :: struct {
	mesh:  ^Mesh,
	flat:  bool,   // a floor: casts no shadow
	image: ^Image3, // instead of the pictures of the mesh; nil = those
	repeat: Vec2,  // how many times pictures repeat
	world: Mat4,   // node-to-world (scale included)
	size:  Vec3,   // multiplies the mesh on top of `world`. It is never less than nothing
	mirrored: bool, // its triangles turn the other way
	color: Vec3,
	glow:  f32,    // light of its own
	casts: bool,   // its shadow of the sun may be seen (fit_shadow)
}

Render_Scene :: struct {
	camera:    Render_Camera,
	light:     Lighting,
	meshes:    [dynamic]Render_Mesh, // visible Mesh3Ds, in tree order
	lamps:     [dynamic]Render_Lamp,
	clouds:    [dynamic]Render_Cloud, // of particles (particles3d.odin)
	antialias: bool,
}

Renderer_Backend :: enum { Auto, Software, GL }

BACKEND_NAMES := [Renderer_Backend]string{.Auto = "auto", .Software = "software", .GL = "gl"}

// project.nuvia `renderer = "auto" | "software"` | "gl". Unknown / unavailable names fall back to software.
parse_backend :: proc(name: string) -> Renderer_Backend {
	for n, b in BACKEND_NAMES { if n == name { return b } }
	if name == "opengl" { return .GL }
	if name != "" { warn("project.nuvia: there is no renderer \"%s\": it can be auto, software or gl", name) }
	return .Auto
}

// What "auto" means. Phones: the GPU (about 12 times less CPU than the software renderer on the one measured), with the
// software renderer as the way out when it is not usable. Elsewhere: software. The view of the editor: the GPU too, that has a
// context for itself there; but on macOS, where nobody has seen it yet.
AUTO_BACKEND :: Renderer_Backend.GL when ODIN_PLATFORM_SUBTARGET == .Android else Renderer_Backend.Software
EDITOR_BACKEND :: Renderer_Backend.Software when ODIN_OS == .Darwin else Renderer_Backend.GL

// Which one draws. Never .Auto.
active_backend :: proc() -> Renderer_Backend {
	if g == nil { return .Software }
	return g.backend != .Auto ? g.backend : g.edit_mode ? EDITOR_BACKEND : AUTO_BACKEND
}

scene_lighting :: proc() -> Lighting {
	l := Lighting{
		sun_dir = vnorm(mat_col(rot_matrix({-50, -30, 0}), 2)), sun_col = {1, 0.96, 0.88},
		sky_top = {0.36, 0.52, 0.86}, sky_bottom = {0.86, 0.92, 1.0}, ambient = 0.45, fog = 0.012,
	}
	if sun := first_shown(.Sun); sun != nil {
		gm := node_global_matrix3(sun)
		l.sun_dir = vnorm(mat_col(gm, 2)) // local +Z points TOWARDS the sun (the light travels along -Z)
		l.sun_col = Vec3{sun.color.r, sun.color.g, sun.color.b} * sun.energy
		l.bands = sun.bands
		l.shadow, l.shadow_range = sun.shadow, sun.shadow_range
	} else if len(nodes_of(.Sun)) > 0 { l.sun_col = {} } // it is there, and off
	if sky := first_shown(.Sky); sky != nil {
		l.sky_top = {sky.color.r, sky.color.g, sky.color.b}
		l.sky_bottom = {sky.color2.r, sky.color2.g, sky.color2.b}
		l.ambient = sky.energy
		l.fog = sky.fog
	}
	return l
}

@(private)
camera_of :: proc(cam: ^Node) -> Render_Camera { return {world = node_global_matrix3(cam), fov = cam.fov, near = cam.near_clip, far = cam.far_clip} }

// Reduces the tree to what a renderer needs, as seen by `cam`. Allocated on the temp allocator (one frame).
extract_render_scene :: proc(cam: ^Node) -> Render_Scene {
	s := Render_Scene{
		camera = camera_of(cam),
		light = scene_lighting(),
		meshes = make([dynamic]Render_Mesh, context.temp_allocator),
		lamps = make([dynamic]Render_Lamp, context.temp_allocator),
		clouds = make([dynamic]Render_Cloud, context.temp_allocator),
		antialias = g.antialias,
	}
	Spot :: struct { m: Mat4, shown: bool } // where it is; and whether it and all that holds it are visible
	all := lists_now().deep[:]
	spots := make([]Spot, len(all), context.temp_allocator)
	for h, i in all {
		n, spot := h.node, &spots[i]
		if !n.visible || (h.from >= 0 && !spots[h.from].shown) { continue }
		spot.shown = true
		if !is_3d(n) { continue }
		spot.m = node_local_matrix3(n)
		if h.from >= 0 && is_3d(all[h.from].node) {
			up := spots[h.from].m
			if n.bone != "" { if b, found := bone_matrix(n); found { up = up * b } }
			spot.m = up * spot.m
		}
		#partial switch n.kind {
		case .Mesh3D:
			m := Render_Mesh{mesh = node_mesh(n), flat = n.model == nil && n.shape == .Plane, image = texture_image3(n.texture), repeat = n.texture_repeat, world = spot.m, size = n.size3, color = {n.color.r, n.color.g, n.color.b}, glow = n.glow}
			for &size, axis in m.size { if size < 0 { size = -size; for k in 0 ..< 3 { m.world[k, axis] = -m.world[k, axis] } } } // it mirrors, as a scale does
			m.mirrored = mat_volume(m.world) < 0
			append(&s.meshes, m)
		case .Particles3D: if c, some := cloud_seen(n, spot.m); some { append(&s.clouds, c) }
		case .Lamp3D:
			if n.energy <= 0 || n.radius <= 0 { continue }
			append(&s.lamps, Render_Lamp{pos = mat_col(spot.m, 3), color = Vec3{n.color.r, n.color.g, n.color.b} * n.energy, reach = n.radius, shadow = n.shadow, slot = -1})
		}
	}
	return s
}
