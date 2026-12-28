package engine

import "core:encoding/base64"
import "core:encoding/json"
import "core:fmt"
import "core:math"
import "core:path/slashpath"
import "core:strconv"
import "core:strings"
import "core:time"
import stbi "vendor:stb/image"

// 3D models from files: .glb / .gltf (glTF 2.0) and .obj + .mtl, reduced to the same `Mesh` the built-in shapes use.
// Written here instead of using a C library so that every platform reads exactly the same (docs/3D.md lists what is read).
// Skeletons, animations and morphs: rig3d.odin. Not supported: Draco compression.

// Pictures for 3D surfaces: plain pixels with smaller and smaller copies, so that far away surfaces do not shimmer.
Image3 :: struct {
	w, h:   int,         // of the biggest level
	levels: [dynamic]Image_Level,
	cutout: bool,        // has see-through pixels (alpha < 50% is not drawn)
	file:   string,      // where it came from ("" = inside a model)
	gl:     GL_Image,    // made on first use (render_gl.odin)
}
Image_Level :: struct { w, h: int, px: []u32 } // 0xAABBGGRR, as decoded

image3_from_bytes :: proc(data: []u8, file := "") -> ^Image3 {
	w, h, ch: i32
	pixels := stbi.load_from_memory(raw_data(data), i32(len(data)), &w, &h, &ch, 4)
	if pixels == nil { return nil }
	defer stbi.image_free(pixels)
	img := new(Image3)
	img.w, img.h, img.file = int(w), int(h), strings.clone(file)
	first := make([]u32, int(w) * int(h))
	copy(first, (cast([^]u32)pixels)[:len(first)])
	for p in first { if p >> 24 < 128 { img.cutout = true; break } }
	append(&img.levels, Image_Level{int(w), int(h), first})
	for {
		up := img.levels[len(img.levels) - 1]
		if up.w == 1 && up.h == 1 { break }
		append(&img.levels, image_half(up, img.cutout))
	}
	if img.cutout { image_edges(img.levels[:]) }
	return img
}

// The same picture at half the size. In one with see-through pixels each colour counts as much as it is seen.
@(private = "file")
image_half :: proc(up: Image_Level, cutout: bool) -> Image_Level {
	lv := Image_Level{w = max(up.w / 2, 1), h = max(up.h / 2, 1)}
	lv.px = make([]u32, lv.w * lv.h)
	for y in 0 ..< lv.h {
		a, b := up.px[min(y * 2, up.h - 1) * up.w:][:up.w], up.px[min(y * 2 + 1, up.h - 1) * up.w:][:up.w]
		for &out, x in lv.px[y * lv.w:][:lv.w] {
			x0, x1 := min(x * 2, up.w - 1), min(x * 2 + 1, up.w - 1)
			four := [4]u32{a[x0], a[x1], b[x0], b[x1]}
			if !cutout { // two colours at a time, each one with room above
				rb, ga := u32(0x00020002), u32(0x00020002)
				for p in four { rb += p & 0x00FF00FF; ga += p >> 8 & 0x00FF00FF }
				out = rb >> 2 & 0x00FF00FF | (ga >> 2 & 0x00FF00FF) << 8
				continue
			}
			sum: [3]u32
			seen: u32
			for p in four { alpha := p >> 24; seen += alpha; for &s, c in sum { s += (p >> uint(c * 8) & 255) * alpha } }
			if seen == 0 { continue }
			for s, c in sum { out |= ((s + seen / 2) / seen) << uint(c * 8) }
			out |= (seen + 2) / 4 << 24
		}
	}
	return lv
}

// A pixel that is not seen takes the colour of those that are around it: near an edge it is mixed with them, and most programs
// leave black there.
@(private = "file")
image_edges :: proc(levels: []Image_Level) {
	#reverse for lv, i in levels[:len(levels) - 1] {
		less := levels[i + 1]
		for y in 0 ..< lv.h {
			for &p, x in lv.px[y * lv.w:][:lv.w] { if p >> 24 == 0 { p = less.px[min(y / 2, less.h - 1) * less.w + min(x / 2, less.w - 1)] & 0x00FFFFFF } }
		}
	}
}

image3_free :: proc(img: ^Image3) {
	if img == nil { return }
	gl_image_free(img)
	for lv in img.levels { delete(lv.px) }
	delete(img.levels); delete(img.file)
	free(img)
}

// The 3D pixels of a texture (same file as in 2D, language versions included). Decoded on first use.
texture_image3 :: proc(tex: ^Texture) -> ^Image3 {
	if tex == nil { return nil }
	texture_look_again(tex)
	if tex.image3 == nil && !tex.no_image3 && !tex.missing {
		data, ok := vfs_read_temp(tex.file)
		if ok { tex.image3 = image3_from_bytes(data, tex.file) }
		tex.no_image3 = tex.image3 == nil // do not try again every frame
	}
	return tex.image3
}

@(private) models: map[string]^Mesh
@(private) model_count: int
@(private = "file") models_missing: map[string]time.Tick // the ones that could not be read, and when it was last tried

is_model_file :: proc(path: string) -> bool {
	p := strings.to_lower(path, context.temp_allocator)
	return strings.has_suffix(p, ".glb") || strings.has_suffix(p, ".gltf") || strings.has_suffix(p, ".obj")
}

// Editor: has any of the models that are in use another file now? It is read again by whoever asks for it next; the nodes that
// already have it keep the old one.
models_refresh :: proc() -> (changed: bool) {
	if vfs.pack != nil { return }
	old := make([dynamic]string, context.temp_allocator)
	for path, m in models { if file_mtime(fmt.tprintf("%s/%s", vfs.root, path)) != m.stamp { append(&old, path) } }
	for path in old { delete_key(&models, path) }
	return len(old) > 0
}

// Reads a model (once: later calls return the same one). nil = it cannot be read; it has said why.
load_model :: proc(path: string) -> ^Mesh {
	p := normalize_path(path)
	if m, ok := models[p]; ok { return m }
	tried, failed := models_missing[p]
	if failed && (vfs.pack != nil || time.duration_seconds(time.tick_since(tried)) < 1) { return nil }
	data, ok := vfs_read_temp(p)
	m: ^Mesh
	err := "it is not there"
	if ok { m, err = parse_model(p, data) }
	if err != "" {
		warn("the model %s cannot be read: %s", p, err)
		if failed { models_missing[p] = time.tick_now() } else { models_missing[strings.clone(p)] = time.tick_now() }
		return nil
	}
	model_count += 1
	m.id = model_count
	m.path = strings.clone(p)
	if vfs.pack == nil { m.stamp = file_mtime(fmt.tprintf("%s/%s", vfs.root, p)) }
	models[m.path] = m
	return m
}

// Changes the model of a Mesh3D; "" goes back to its shape. False = it cannot be read (the shape is drawn instead).
mesh_set_model :: proc(n: ^Node, path: string) -> bool {
	p := normalize_path(path)
	if n.model != nil && n.model_path == p { return true }
	set_text(&n.model_path, p)
	pose_free(n)
	n.model = p == "" ? nil : load_model(n.model_path)
	mesh_replay(n)
	return n.model != nil || n.model_path == ""
}

parse_model :: proc(path: string, data: []u8) -> (^Mesh, string) {
	low := strings.to_lower(path, context.temp_allocator)
	m := new(Mesh)
	err: string
	if strings.has_suffix(low, ".obj") { err = parse_obj(m, path, string(data)) } else { err = parse_gltf(m, path, data) }
	if err == "" && len(m.idx) == 0 { err = "it has no triangles" }
	if err == "" && (!are_places(m.pos[:]) || (m.rig != nil && !are_places(m.rig.pos[:]))) { err = "it has points that are nowhere (damaged file?)" }
	if err != "" { mesh_free(m); return nil, err }
	mesh_finish(m)
	return m, ""
}

@(private = "file") MODEL_FAR  :: 1e9       // nothing in a file is so far, or so large: neither is what is not a number
@(private = "file") MODEL_MOST :: 8_000_000 // vertices

@(private = "file")
sane :: proc(v: f32) -> bool { return v > -MODEL_FAR && v < MODEL_FAR }

@(private = "file")
are_places :: proc(list: []Vec3) -> bool {
	for p in list { if !(vdot(p, p) < MODEL_FAR * MODEL_FAR) { return false } }
	return true
}

@(private)
mesh_free :: proc(m: ^Mesh) {
	for img in m.images { image3_free(img) }
	rig_free(m.rig)
	delete(m.pos); delete(m.nrm); delete(m.uv); delete(m.idx); delete(m.parts); delete(m.images)
	free(m)
}

// Box of the mesh and, for each part, the vertices it uses.
@(private)
mesh_finish :: proc(m: ^Mesh) {
	m.lo, m.hi = m.pos[m.idx[0]], m.pos[m.idx[0]]
	for v in m.idx { p := m.pos[v]; for i in 0 ..< 3 { m.lo[i], m.hi[i] = min(m.lo[i], p[i]), max(m.hi[i], p[i]) } }
	for &part in m.parts {
		lo, hi := max(int), 0
		for v in m.idx[part.first:part.first + part.count] { lo, hi = min(lo, int(v)), max(hi, int(v) + 1) }
		part.vfirst, part.vcount = min(lo, hi), max(hi - lo, 0)
	}
}

// Vertices without a normal get the one of their triangle (flat faces), which means one vertex per corner.
@(private)
flat_normals :: proc(m: ^Mesh, first_vert, first_idx: int, origin: ^[dynamic]u32 = nil) { // origin: which vertex each one was
	tmp := context.temp_allocator
	idx := make([]u32, len(m.idx) - first_idx, tmp); copy(idx, m.idx[first_idx:])
	pos, nrm := make([]Vec3, len(m.pos) - first_vert, tmp), make([]Vec3, len(m.pos) - first_vert, tmp)
	uv := make([]Vec2, len(pos), tmp)
	skin: []Skin_Vtx
	if m.rig != nil { skin = make([]Skin_Vtx, len(pos), tmp); copy(skin, m.rig.skin[first_vert:]); resize(&m.rig.skin, first_vert) }
	copy(pos, m.pos[first_vert:]); copy(nrm, m.nrm[first_vert:]); copy(uv, m.uv[first_vert:])
	resize(&m.pos, first_vert); resize(&m.nrm, first_vert); resize(&m.uv, first_vert); resize(&m.idx, first_idx)
	for i := 0; i + 2 < len(idx); i += 3 {
		t := [3]int{int(idx[i]) - first_vert, int(idx[i + 1]) - first_vert, int(idx[i + 2]) - first_vert}
		flat := vnorm(vcross(pos[t[1]] - pos[t[0]], pos[t[2]] - pos[t[0]]))
		for v in t {
			append(&m.idx, u32(len(m.pos)))
			if origin != nil { append(origin, u32(v)) }
			append(&m.pos, pos[v]); append(&m.uv, uv[v]); append(&m.nrm, nrm[v] == {} ? flat : nrm[v])
			if m.rig != nil { append(&m.rig.skin, skin[v]) }
		}
	}
}

// ---------------- glTF ----------------

@(private = "file")
Gltf :: struct {
	root:    json.Object,
	dir:     string,
	buffers: [][]u8,
	mesh:    ^Mesh,
	images:  map[int]^Image3,
	seen:    []bool,      // nodes already read: each has one parent, damaged files may say otherwise
	skins:   map[int]Skin,
	morphs:  map[int][]int, // of each node with a mesh: its shape keys, in Rig.morphs
}
@(private = "file")
Skin :: struct { first, count: int } // in Rig.bones

@(private = "file")
num :: proc(o: json.Object, key: string, def: f64 = 0) -> f64 {
	#partial switch v in o[key] {
	case json.Integer: return clamp(f64(v), -1e12, 1e12) // so that adding a few of them never overflows
	case json.Float: return clamp(f64(v), -1e12, 1e12)
	}
	return def
}
@(private = "file")
arr :: proc(o: json.Object, key: string) -> json.Array { a, _ := o[key].(json.Array); return a }
@(private = "file")
obj :: proc(o: json.Object, key: string) -> json.Object { a, _ := o[key].(json.Object); return a }
@(private = "file")
str :: proc(o: json.Object, key: string) -> string { a, _ := o[key].(json.String); return string(a) }
// The i-th object of a list; ok = false when it is not there (broken files must not crash the engine).
@(private = "file")
at :: proc(a: json.Array, i: int) -> (json.Object, bool) {
	if i < 0 || i >= len(a) { return nil, false }
	o, ok := a[i].(json.Object)
	return o, ok
}
// False = there are fewer, or some is not good: `out` stays as it was.
@(private = "file")
floats :: proc(a: json.Array, out: []f32) -> bool {
	got: [16]f32
	if len(a) < len(out) { return false }
	for i in 0 ..< len(out) {
		#partial switch v in a[i] {
		case json.Integer: got[i] = f32(v)
		case json.Float: got[i] = f32(v)
		case: return false
		}
		if !sane(got[i]) { return false }
	}
	copy(out, got[:])
	return true
}

@(private = "file")
u32_at :: proc(d: []u8, i: int) -> u32 { return u32(d[i]) | u32(d[i + 1]) << 8 | u32(d[i + 2]) << 16 | u32(d[i + 3]) << 24 }

// Bytes behind a uri: data:...;base64,... or a file next to the model, whose name may have letters as %C3%B1.
@(private = "file")
read_uri :: proc(dir, uri: string) -> ([]u8, bool) {
	if strings.has_prefix(uri, "data:") {
		i := strings.index(uri, ";base64,")
		if i < 0 { return nil, false }
		data, err := base64.decode(uri[i + 8:], allocator = context.temp_allocator)
		return data, err == nil
	}
	return read_beside(dir, uri_name(uri))
}

@(private = "file")
uri_name :: proc(uri: string) -> string {
	name := make([dynamic]u8, 0, len(uri), context.temp_allocator)
	for i := 0; i < len(uri); i += 1 {
		if uri[i] == '%' && i + 2 < len(uri) { if v, ok := strconv.parse_uint(uri[i + 1:i + 3], 16); ok { append(&name, u8(v)); i += 2; continue } }
		append(&name, uri[i])
	}
	return string(name[:])
}

// The other files that a .gltf, an .obj or an .mtl needs, as they are written there: from its own folder. (In the temp allocator.)
model_names :: proc(path: string, data: []u8) -> []string {
	names := make([dynamic]string, context.temp_allocator)
	if strings.has_suffix(strings.to_lower(path, context.temp_allocator), ".gltf") {
		root, _ := json_object(data, true)
		for list in ([]string{"buffers", "images"}) {
			for i in 0 ..< len(arr(root, list)) {
				it, _ := at(arr(root, list), i)
				if uri := str(it, "uri"); uri != "" && !strings.has_prefix(uri, "data:") { append(&names, uri_name(uri)) }
			}
		}
		return names[:]
	}
	rest := string(data)
	for line in strings.split_lines_iterator(&rest) {
		line := line
		switch next_word(&line) {
		case "mtllib": append(&names, strings.trim_space(line))
		case "map_Kd": append(&names, map_name(line))
		}
	}
	return names[:]
}

// A file that a model names, from its own folder. Some programs write where it was in the computer of who made it: then the file
// of that name that is next to the model.
@(private = "file")
read_beside :: proc(dir, name: string) -> ([]u8, bool) {
	path := model_beside(dir, name)
	if path == "" { return nil, false }
	return vfs_read_temp(path)
}

// Where the file that a model names is: where it says, from the folder of the model, or next to it. "" = in neither.
model_beside :: proc(dir, name: string, there: proc(path: string) -> bool = vfs_exists) -> string {
	path := normalize_path(slashpath.join({dir, name}, context.temp_allocator))
	if there(path) { return path }
	path = normalize_path(name)
	path = normalize_path(slashpath.join({dir, path[strings.last_index_byte(path, '/') + 1:]}, context.temp_allocator))
	return there(path) ? path : ""
}

@(private)
parse_gltf :: proc(m: ^Mesh, path: string, data: []u8) -> string {
	text := data
	bin: []u8
	if len(data) >= 20 && string(data[:4]) == "glTF" {
		if u32_at(data, 4) != 2 { return "only glTF 2.0 is supported" }
		text = nil
		for p := 12; p + 8 <= len(data); {
			size, kind := int(u32_at(data, p)), u32_at(data, p + 4)
			if size < 0 || size > len(data) - p - 8 { return "the file is cut short" }
			chunk := data[p + 8:p + 8 + size]
			if kind == 0x4E4F534A && text == nil { text = chunk } else if kind == 0x004E4942 && bin == nil { bin = chunk }
			p += 8 + size
		}
	}
	root, problem := json_object(text, true)
	if problem != "" || root == nil { return "it is not a valid glTF file" }
	for e in arr(root, "extensionsRequired") {
		name, _ := e.(json.String)
		switch string(name) {
		case "KHR_materials_unlit", "KHR_texture_transform", "KHR_mesh_quantization": // harmless or handled
		case: return fmt.tprintf("it needs the glTF extension %s, which Nuvia does not read", string(name))
		}
	}
	gl := Gltf{root = root, dir = slashpath.dir(path, context.temp_allocator), mesh = m}
	gl.images = make(map[int]^Image3, 8, context.temp_allocator)
	gl.skins = make(map[int]Skin, 8, context.temp_allocator)
	gl.seen = make([]bool, len(arr(root, "nodes")), context.temp_allocator)
	gl.morphs = make(map[int][]int, 8, context.temp_allocator)
	has_morphs := false
	for i in 0 ..< len(arr(root, "meshes")) { msh, _ := at(arr(root, "meshes"), i); if morph_count(msh) > 0 { has_morphs = true } }
	if has_morphs || len(arr(root, "animations")) > 0 || len(arr(root, "skins")) > 0 {
		m.rig = new(Rig)
		m.rig.nodes = make([]Rig_Node, len(gl.seen))
		for &n in m.rig.nodes { n.parent = -1; n.rest = {q = {0, 0, 0, 1}, s = {1, 1, 1}} }
	}
	list := arr(root, "buffers")
	gl.buffers = make([][]u8, len(list), context.temp_allocator)
	for i in 0 ..< len(list) {
		b, _ := at(list, i)
		if uri := str(b, "uri"); uri != "" {
			d, ok := read_uri(gl.dir, uri)
			if !ok { return fmt.tprintf("cannot read its data file %s", len(uri) > 60 ? "(embedded)" : uri) }
			gl.buffers[i] = d
		} else { gl.buffers[i] = bin }
	}

	scenes := arr(root, "scenes")
	if scene, ok := at(scenes, int(num(root, "scene"))); ok {
		for n in arr(scene, "nodes") { if i, is_int := n.(json.Integer); is_int { if e := gltf_tree(&gl, int(i)); e != "" { return e } } }
	} else {
		nodes := arr(root, "nodes") // no scene: start at the nodes that are nobody's child
		child := make([]bool, len(nodes), context.temp_allocator)
		for i in 0 ..< len(nodes) { n, _ := at(nodes, i); for c in arr(n, "children") { if k, is_int := c.(json.Integer); is_int && k >= 0 && int(k) < len(child) { child[k] = true } } }
		for i in 0 ..< len(nodes) { if !child[i] { if e := gltf_tree(&gl, i); e != "" { return e } } }
	}
	if m.rig != nil {
		if e := gltf_clips(&gl); e != "" { return e }
		r := m.rig
		if len(m.pos) == 0 || len(m.idx) == 0 { return "" }
		// the mesh itself is the model at rest
		r.pos, r.nrm = m.pos, m.nrm
		m.pos, m.nrm = make([dynamic]Vec3, len(r.pos)), make([dynamic]Vec3, len(r.pos))
		rest := make([]Local3, len(r.nodes), context.temp_allocator)
		weights := make([]f32, len(r.morphs), context.temp_allocator)
		rig_sample(r, -1, 0, rest, weights)
		pos, nrm := make([]Vec3, len(r.pos), context.temp_allocator), make([]Vec3, len(r.pos), context.temp_allocator)
		rig_morph(r, weights, pos, nrm)
		rig_skin(r, rest, pos, nrm, m.pos[:], m.nrm[:])
		if len(r.clips) == 0 && len(r.morphs) == 0 { // nothing will move the vertices: only the bones are kept, for what hangs from them
			delete(r.pos); delete(r.nrm); delete(r.skin); delete(r.bones)
			r.pos, r.nrm, r.skin, r.bones = nil, nil, nil, nil
		}
	}
	return ""
}

// A node with all it has inside, parents first.
@(private = "file")
gltf_tree :: proc(gl: ^Gltf, top: int) -> string {
	Place :: struct { node, parent: int, at: Mat4 } // where its parent is
	left := make([dynamic]Place, context.temp_allocator) // a list and not calls: a chain of bones can be very long
	append(&left, Place{top, -1, Mat4(1)})
	for len(left) > 0 {
		p := pop(&left)
		n, ok := at(arr(gl.root, "nodes"), p.node)
		if !ok || gl.seen[p.node] { continue }
		gl.seen[p.node] = true
		world, problem := gltf_node(gl, n, p.node, p.at, p.parent)
		if problem != "" { return problem }
		#reverse for c in arr(n, "children") { if i, is_int := c.(json.Integer); is_int { append(&left, Place{int(i), p.node, world}) } }
	}
	return ""
}

@(private = "file")
gltf_node :: proc(gl: ^Gltf, n: json.Object, index: int, parent: Mat4, parent_index: int) -> (world: Mat4, problem: string) {
	local := Mat4(1)
	rest := Local3{q = {0, 0, 0, 1}, s = {1, 1, 1}}
	mv: [16]f32
	fixed := floats(arr(n, "matrix"), mv[:])
	if fixed {
		for c in 0 ..< 4 { for r in 0 ..< 4 { local[r, c] = mv[c * 4 + r] } }
	} else {
		floats(arr(n, "translation"), rest.t[:]); floats(arr(n, "scale"), rest.s[:]); floats(arr(n, "rotation"), rest.q[:])
		local = local3_matrix(rest)
	}
	world = parent * local
	if r := gl.mesh.rig; r != nil {
		r.nodes[index] = {parent = parent_index, rest = rest, fixed = fixed, mat = local}
		append(&r.order, index)
		_, skinned := n["skin"]
		if name := str(n, "name"); name != "" && !skinned { r.nodes[index].name = strings.clone(name) } // a skinned mesh is not a bone
	}
	if _, has := n["mesh"]; has {
		if msh, found := at(arr(gl.root, "meshes"), int(num(n, "mesh", -1))); found {
			skin: Skin
			if gl.mesh.rig != nil {
				ok: bool
				if skin, ok = gltf_skin(gl, int(num(n, "skin", -1)), index); !ok { return world, "its skeleton does not add up (damaged file?)" }
			}
			morphs := gltf_morphs(gl, msh, n)
			if morphs != nil { gl.morphs[index] = morphs }
			prims := arr(msh, "primitives")
			for i in 0 ..< len(prims) { if p, pok := at(prims, i); pok { if e := gltf_primitive(gl, p, world, skin, morphs); e != "" { return world, e } } }
		}
	}
	return
}

@(private = "file")
morph_count :: proc(msh: json.Object) -> int {
	count := 0
	prims := arr(msh, "primitives")
	for i in 0 ..< len(prims) { p, _ := at(prims, i); count = max(count, len(arr(p, "targets"))) }
	return count
}

// The shape keys of a mesh as places in Rig.morphs. Names come from `extras`, where every program puts them.
@(private = "file")
gltf_morphs :: proc(gl: ^Gltf, msh, node: json.Object) -> []int {
	count := morph_count(msh)
	if count == 0 { return nil }
	r := gl.mesh.rig
	out := make([]int, count, context.temp_allocator)
	names := arr(obj(msh, "extras"), "targetNames")
	rest := arr(node, "weights")
	if len(rest) == 0 { rest = arr(msh, "weights") }
	for &id, i in out {
		name := ""
		if i < len(names) { s, _ := names[i].(json.String); name = string(s) }
		clean := make([]u8, len(name), context.temp_allocator) // it must fit in a line of a scene
		for c, k in transmute([]u8)name { clean[k] = c < 32 || c == '=' || c == '#' || c == '"' ? '_' : c }
		name = strings.trim_space(string(clean))
		given := name != ""
		if !given { name = fmt.tprintf("morph%d", i + 1) }
		id = -1
		for try := 2; ; try += 1 {
			taken := -1
			for m, k in r.morphs { if m.name == name { taken = k; break } }
			if taken < 0 { break }
			if given { id = taken; break }
			name = fmt.tprintf("morph%d_%d", i + 1, try)
		}
		if id < 0 { id = len(r.morphs); append(&r.morphs, Rig_Morph{name = strings.clone(name)}) }
		if i < len(rest) {
			#partial switch v in rest[i] {
			case json.Integer: r.morphs[id].rest = f32(clamp(f64(v), -MORPH_MAX, MORPH_MAX))
			case json.Float: r.morphs[id].rest = f32(clamp(f64(v), -MORPH_MAX, MORPH_MAX))
			}
		}
	}
	return out
}

// The bones that move a mesh: those of its skin or, without one, the node it is in (count = 1).
@(private = "file")
gltf_skin :: proc(gl: ^Gltf, index, node: int) -> (Skin, bool) {
	r := gl.mesh.rig
	s, has := at(arr(gl.root, "skins"), index)
	if !has {
		if len(r.bones) >= 65535 { return {}, false }
		append(&r.bones, Rig_Bone{node, Mat4(1)})
		return {len(r.bones) - 1, 0}, true
	}
	if done, ok := gl.skins[index]; ok { return done, true }
	joints := arr(s, "joints")
	out := Skin{len(r.bones), len(joints)}
	if out.count == 0 || out.first + out.count > 65535 { return {}, false }
	inv: Accessor
	if _, given := s["inverseBindMatrices"]; given {
		err: string
		inv, err = accessor(gl, int(num(s, "inverseBindMatrices", -1)))
		if err != "" || inv.comps != 16 || inv.kind != 5126 || inv.count < out.count { return {}, false }
	}
	for j, i in joints {
		k, is_int := j.(json.Integer)
		if !is_int || k < 0 || int(k) >= len(r.nodes) { return {}, false }
		b := Rig_Bone{int(k), Mat4(1)}
		if inv.data != nil { for c in 0 ..< 4 { for row in 0 ..< 3 { b.inv[row, c] = read_f32(&inv, i, c * 4 + row) } } }
		append(&r.bones, b)
	}
	gl.skins[index] = out
	return out, true
}

@(private = "file")
gltf_clips :: proc(gl: ^Gltf) -> string {
	r := gl.mesh.rig
	list := arr(gl.root, "animations")
	for i in 0 ..< len(list) {
		a, _ := at(list, i)
		append(&r.clips, Clip{name = strings.clone(str(a, "name") != "" ? str(a, "name") : fmt.tprintf("clip%d", i + 1))})
		clip := &r.clips[i]
		start, end := f32(1e30), f32(0)
		channels, samplers := arr(a, "channels"), arr(a, "samplers")
		for j in 0 ..< len(channels) {
			o, _ := at(channels, j)
			target := obj(o, "target")
			c := Channel{node = int(num(target, "node", -1))}
			if c.node < 0 || c.node >= len(r.nodes) { continue }
			switch str(target, "path") {
			case "translation": c.path = .Move
			case "rotation": c.path = .Turn
			case "scale": c.path = .Scale
			case "weights": c.path = .Morph
			case: continue
			}
			s, found := at(samplers, int(num(o, "sampler", -1)))
			if !found { return "its animations do not add up (damaged file?)" }
			switch str(s, "interpolation") {
			case "STEP": c.kind = .Step
			case "CUBICSPLINE": c.kind = .Cubic
			}
			times, err := accessor(gl, int(num(s, "input", -1)))
			if err != "" { return err }
			values, err2 := accessor(gl, int(num(s, "output", -1)))
			if err2 != "" { return err2 }
			per := c.kind == .Cubic ? 3 : 1
			if c.path == .Morph { // the values of all the shape keys of the mesh, time after time: one channel for each
				ids := gl.morphs[c.node]
				if len(ids) == 0 { continue }
				if times.comps != 1 || values.comps != 1 || values.count < times.count * per * len(ids) { return "its animations do not add up (damaged file?)" }
				for id, which in ids {
					one := Channel{node = id, path = .Morph, kind = c.kind, times = make([]f32, times.count), values = make([][4]f32, times.count * per)}
					for &t, k in one.times { t = read_f32(&times, k, 0) }
					for &v, k in one.values { v[0] = read_f32(&values, k * len(ids) + which, 0) }
					append(&clip.channels, one)
					if !channel_good(&one) { return "its animations do not add up (damaged file?)" }
				}
				start, end = min(start, read_f32(&times, 0, 0)), max(end, read_f32(&times, times.count - 1, 0))
				continue
			}
			if times.comps != 1 || values.comps != (c.path == .Turn ? 4 : 3) || values.count < times.count * per { return "its animations do not add up (damaged file?)" }
			c.times, c.values = make([]f32, times.count), make([][4]f32, times.count * per)
			for &t, k in c.times { t = read_f32(&times, k, 0) }
			for &v, k in c.values { for m in 0 ..< values.comps { v[m] = read_f32(&values, k, m) } }
			append(&clip.channels, c)
			if !channel_good(&c) { return "its animations do not add up (damaged file?)" }
			start, end = min(start, c.times[0]), max(end, c.times[times.count - 1])
		}
		if len(clip.channels) == 0 { continue }
		for c in clip.channels { for &t in c.times { t -= start } } // many programs start at frame 1: that would be a pause
		clip.length = max(end - start, 0)
	}
	return ""
}

@(private = "file")
channel_good :: proc(c: ^Channel) -> bool {
	for t in c.times { if !sane(t) { return false } }
	for v in c.values { for x in v { if !sane(x) { return false } } }
	return true
}

@(private = "file")
Accessor :: struct { data: []u8, count, stride, comps, kind: int, normalized: bool }

@(private = "file")
view_data :: proc(gl: ^Gltf, index, offset, size, count: int) -> (data: []u8, stride: int, ok: bool) {
	view := at(arr(gl.root, "bufferViews"), index) or_return
	bi := int(num(view, "buffer", -1))
	if bi < 0 || bi >= len(gl.buffers) { return }
	buf := gl.buffers[bi]
	stride = int(num(view, "byteStride"))
	if stride == 0 { stride = size }
	start := int(num(view, "byteOffset")) + offset
	if count <= 0 || count > 50_000_000 || start < 0 || stride < size || stride > 4096 || start + stride * (count - 1) + size > len(buf) { return }
	return buf[start:], stride, true
}

// blank: it may have no data at all, which means zeros (shape keys that leave a part of the mesh as it is).
@(private = "file")
accessor :: proc(gl: ^Gltf, index: int, blank := false) -> (a: Accessor, err: string) {
	BAD :: "its data does not add up (damaged file?)"
	o, ok := at(arr(gl.root, "accessors"), index)
	if !ok { return a, BAD }
	a.count, a.kind = int(num(o, "count")), int(num(o, "componentType"))
	a.normalized, _ = o["normalized"].(json.Boolean)
	switch str(o, "type") {
	case "SCALAR": a.comps = 1
	case "VEC2": a.comps = 2
	case "VEC3": a.comps = 3
	case "VEC4": a.comps = 4
	case "MAT4": a.comps = 16
	case: return a, BAD
	}
	size := 0
	switch a.kind {
	case 5120, 5121: size = 1
	case 5122, 5123: size = 2
	case 5125, 5126: size = 4
	case: return a, BAD
	}
	size *= a.comps
	_, has_view := o["bufferView"]
	sparse, is_sparse := o["sparse"].(json.Object)
	if has_view {
		if a.data, a.stride, ok = view_data(gl, int(num(o, "bufferView", -1)), int(num(o, "byteOffset")), size, a.count); !ok { return a, BAD }
	} else {
		@(static) zeros: [64]u8
		if !(blank || is_sparse) || a.count <= 0 { return a, BAD }
		a.data = zeros[:]
	}
	if !is_sparse { return a, "" }
	// sparse: all of that, but for a few values that come apart
	changes := int(num(sparse, "count"))
	at_, what := obj(sparse, "indices"), obj(sparse, "values")
	if a.count > 4_000_000 || changes <= 0 || changes > a.count { return a, BAD }
	places := Accessor{kind = int(num(at_, "componentType"))}
	values: []u8
	stride: int
	if places.data, places.stride, ok = view_data(gl, int(num(at_, "bufferView", -1)), int(num(at_, "byteOffset")), places.kind == 5125 ? 4 : (places.kind == 5123 ? 2 : 1), changes); !ok { return a, BAD }
	if values, stride, ok = view_data(gl, int(num(what, "bufferView", -1)), int(num(what, "byteOffset")), size, changes); !ok { return a, BAD }
	full := make([]u8, a.count * size, context.temp_allocator)
	if has_view { for i in 0 ..< a.count { copy(full[i * size:][:size], a.data[i * a.stride:][:size]) } }
	for i in 0 ..< changes {
		place := int(read_index(&places, i))
		if place >= a.count { return a, BAD }
		copy(full[place * size:][:size], values[i * stride:][:size])
	}
	a.data, a.stride = full, size
	return a, ""
}

@(private = "file")
read_f32 :: proc(a: ^Accessor, i, c: int) -> f32 {
	p := i * a.stride
	switch a.kind {
	case 5126: return transmute(f32)u32_at(a.data, p + c * 4)
	case 5121: v := f32(a.data[p + c]); return a.normalized ? v / 255 : v
	case 5120: v := f32(i8(a.data[p + c])); return a.normalized ? max(v / 127, -1) : v
	case 5123: v := f32(u16(a.data[p + c * 2]) | u16(a.data[p + c * 2 + 1]) << 8); return a.normalized ? v / 65535 : v
	case 5122: v := f32(i16(u16(a.data[p + c * 2]) | u16(a.data[p + c * 2 + 1]) << 8)); return a.normalized ? max(v / 32767, -1) : v
	}
	return 0
}

@(private = "file")
read_index :: proc(a: ^Accessor, i: int) -> u32 {
	p := i * a.stride
	switch a.kind {
	case 5125: return u32_at(a.data, p)
	case 5123: return u32(a.data[p]) | u32(a.data[p + 1]) << 8
	case 5121: return u32(a.data[p])
	}
	return max(u32)
}

// glTF colours are linear light; the engine works with screen colours, like the 2D side.
@(private = "file")
to_screen :: proc(v: f32) -> f32 {
	c := clamp(v, 0, 1)
	return c <= 0.0031308 ? c * 12.92 : 1.055 * math.pow(c, 1 / 2.4) - 0.055
}

@(private = "file")
gltf_primitive :: proc(gl: ^Gltf, p: json.Object, node_world: Mat4, skin: Skin, morphs: []int) -> string {
	mode := int(num(p, "mode", 4))
	if mode < 4 { return "" } // points and lines
	BAD :: "its data does not add up (damaged file?)"
	m := gl.mesh
	world := m.rig != nil ? Mat4(1) : node_world // with a rig, the bones place the vertices
	attrs := obj(p, "attributes")
	pos, err := accessor(gl, int(num(attrs, "POSITION", -1)))
	if err != "" { return err }
	if pos.comps != 3 { return "its positions are not 3D" }
	order: Accessor
	_, ordered := p["indices"]
	if ordered { if order, err = accessor(gl, int(num(p, "indices", -1))); err != "" { return err } }
	first_vert, first_idx := len(m.pos), len(m.idx)
	corners := ordered ? order.count : pos.count
	if first_vert + max(pos.count, corners) > MODEL_MOST || first_idx + corners > 3 * MODEL_MOST { return "it is too large: more than 8 million points" }

	mat, _ := at(arr(gl.root, "materials"), int(num(p, "material", -1)))
	pbr := obj(mat, "pbrMetallicRoughness")
	picture := obj(pbr, "baseColorTexture")
	moved := obj(obj(picture, "extensions"), "KHR_texture_transform")
	uv_set := fmt.tprintf("TEXCOORD_%d", int(num(moved, "texCoord", num(picture, "texCoord")))) // there may be several

	// normals go with the inverse transpose; the cofactors work for mirrored and squashed nodes too
	cx, cy, cz, o := mat_col(world, 0), mat_col(world, 1), mat_col(world, 2), mat_col(world, 3)
	nx, ny, nz := vcross(cy, cz), vcross(cz, cx), vcross(cx, cy)
	mirrored := vdot(cx, nx) < 0
	for i in 0 ..< pos.count {
		v := Vec3{read_f32(&pos, i, 0), read_f32(&pos, i, 1), read_f32(&pos, i, 2)}
		append(&m.pos, o + cx * v.x + cy * v.y + cz * v.z)
	}
	resize(&m.nrm, len(m.pos)); resize(&m.uv, len(m.pos))
	has_normals := false
	if _, has := attrs["NORMAL"]; has {
		a, e := accessor(gl, int(num(attrs, "NORMAL", -1)))
		if e != "" { return e }
		if a.count >= pos.count && a.comps == 3 {
			has_normals = true
			for i in 0 ..< pos.count {
				n := vnorm(nx * read_f32(&a, i, 0) + ny * read_f32(&a, i, 1) + nz * read_f32(&a, i, 2))
				m.nrm[first_vert + i] = mirrored ? -n : n
				if n == {} { has_normals = false } // that one takes the one of its triangle
			}
		}
	}
	if _, has := attrs[uv_set]; has {
		a, e := accessor(gl, int(num(attrs, uv_set, -1)))
		if e != "" { return e }
		if a.count >= pos.count && a.comps == 2 {
			for i in 0 ..< pos.count { if u, v := read_f32(&a, i, 0), read_f32(&a, i, 1); sane(u) && sane(v) { m.uv[first_vert + i] = {u, v} } }
		}
	}
	if m.rig != nil {
		resize(&m.rig.skin, len(m.pos))
		for &s in m.rig.skin[first_vert:] { s = {bone = {0 = u16(skin.first)}, weight = {0 = 1}} }
		if skin.count > 0 {
			j, e := accessor(gl, int(num(attrs, "JOINTS_0", -1)))
			w, e2 := accessor(gl, int(num(attrs, "WEIGHTS_0", -1)))
			if e != "" || e2 != "" || j.comps != 4 || w.comps != 4 || j.count < pos.count || w.count < pos.count { return "its skeleton does not add up (damaged file?)" }
			j.normalized = false
			for i in 0 ..< pos.count {
				s := Skin_Vtx{bone = {0 ..< 4 = u16(skin.first)}}
				sum: f32
				for k in 0 ..< 4 {
					weight := read_f32(&w, i, k)
					if !(weight > 0 && weight < 1e6) { continue }
					bone := int(read_f32(&j, i, k))
					if bone < 0 || bone >= skin.count { return "its skeleton does not add up (damaged file?)" }
					s.bone[k], s.weight[k] = u16(skin.first + bone), weight
					sum += weight
				}
				if sum > 0 { s.weight /= sum } else { s.weight[0] = 1 }
				m.rig.skin[first_vert + i] = s
			}
		}
	}
	for i in 0 ..< (mode == 4 ? corners / 3 : corners - 2) {
		t := [3]int{3 * i, 3 * i + 1, 3 * i + 2}
		switch mode {
		case 4:
		case 5: t = {i, i + 1 + i % 2, i + 2 - i % 2} // a strip: each one goes on from the last side of the one before
		case 6: t = {i + 1, i + 2, 0}                 // a fan: all of them share the first corner
		case: return BAD
		}
		if ordered { for &k in t { k = int(read_index(&order, k)) } }
		if max(t[0], t[1], t[2]) >= pos.count { return BAD }
		if mirrored { t[1], t[2] = t[2], t[1] }
		append(&m.idx, u32(first_vert + t[0]), u32(first_vert + t[1]), u32(first_vert + t[2]))
	}
	origin := make([dynamic]u32, context.temp_allocator)
	if !has_normals { flat_normals(m, first_vert, first_idx, &origin) }
	verts, one_side, flipped := len(m.pos) - first_vert, len(m.idx), false
	if m.rig != nil && skin.count == 0 { // mirrored by its bone: the triangles turn around
		x, y, z := mat_col(node_world, 0), mat_col(node_world, 1), mat_col(node_world, 2)
		if vdot(x, vcross(y, z)) < 0 { flipped = true; for i := first_idx; i + 2 < len(m.idx); i += 3 { m.idx[i + 1], m.idx[i + 2] = m.idx[i + 2], m.idx[i + 1] } }
	}

	part := Mesh_Part{first = first_idx, color = {1, 1, 1}}
	c: [3]f32
	if floats(arr(pbr, "baseColorFactor"), c[:]) { part.color = {to_screen(c.r), to_screen(c.g), to_screen(c.b)} }
	if picture != nil { part.image = gltf_image(gl, int(num(picture, "index", -1))) }
	if moved != nil {
		off, sc := [2]f32{}, [2]f32{1, 1}
		floats(arr(moved, "offset"), off[:]); floats(arr(moved, "scale"), sc[:])
		sin, cos := math.sincos(f32(clamp(num(moved, "rotation"), -1000, 1000)))
		for &uv in m.uv[first_vert:] { p := uv * sc; uv = Vec2{cos * p.x - sin * p.y, sin * p.x + cos * p.y} + off }
	}
	if both, _ := mat["doubleSided"].(json.Boolean); both { two_sided(m, first_vert, first_idx) }
	targets := arr(p, "targets")
	for id, k in morphs {
		target, found := at(targets, k)
		if !found { continue }
		if e := gltf_target(gl, target, &m.rig.morphs[id], pos.count, first_vert, verts, m.idx[first_idx:one_side], origin[:], flipped); e != "" { return e }
	}
	part.count = len(m.idx) - first_idx
	see_through := str(mat, "alphaMode")
	part.cutout = part.image != nil && part.image.cutout && (see_through == "MASK" || see_through == "BLEND")
	append(&m.parts, part)
	return ""
}

// One shape key of a primitive. verts: its vertices, without the copy that two_sided adds after them.
@(private = "file")
gltf_target :: proc(gl: ^Gltf, target: json.Object, morph: ^Rig_Morph, count, first_vert, verts: int, idx: []u32, origin: []u32, flipped: bool) -> string {
	m := gl.mesh
	move, turn := make([]Vec3, verts, context.temp_allocator), make([]Vec3, verts, context.temp_allocator)
	read :: proc(gl: ^Gltf, target: json.Object, key: string, count: int, origin: []u32, out: []Vec3) -> string {
		a, e := accessor(gl, int(num(target, key, -1)), blank = true)
		if e != "" { return e }
		if a.comps != 3 || a.count < count { return "its shape keys do not add up (damaged file?)" }
		for &v, i in out { from := len(origin) > 0 ? int(origin[i]) : i; v = {read_f32(&a, from, 0), read_f32(&a, from, 1), read_f32(&a, from, 2)} }
		return are_places(out) ? "" : "its shape keys do not add up (damaged file?)"
	}
	if _, has := target["POSITION"]; has { if e := read(gl, target, "POSITION", count, origin, move); e != "" { return e } }
	if _, has := target["NORMAL"]; has && len(origin) == 0 {
		if e := read(gl, target, "NORMAL", count, origin, turn); e != "" { return e }
	} else { // as much as the surface turns
		faces :: proc(pos, move: []Vec3, idx: []u32, first: int, out: []Vec3) {
			for i := 0; i + 2 < len(idx); i += 3 {
				a, b, c := int(idx[i]) - first, int(idx[i + 1]) - first, int(idx[i + 2]) - first
				p := pos[a] + move[a]
				n := vcross(pos[b] + move[b] - p, pos[c] + move[c] - p)
				out[a] += n; out[b] += n; out[c] += n
			}
		}
		before, still := make([]Vec3, verts, context.temp_allocator), make([]Vec3, verts, context.temp_allocator)
		pos := m.pos[first_vert:first_vert + verts]
		faces(pos, still, idx, first_vert, before)
		faces(pos, move, idx, first_vert, turn)
		for &t, i in turn { t = vnorm(t) - vnorm(before[i]); if flipped { t = -t } }
	}
	both := len(m.pos) - first_vert > verts
	for d, i in move {
		n := turn[i]
		if abs(n.x) + abs(n.y) + abs(n.z) < 1e-4 { n = {} }
		if d == {} && n == {} { continue }
		append(&morph.deltas, Morph_Delta{u32(first_vert + i), d, n})
		if both { append(&morph.deltas, Morph_Delta{u32(first_vert + verts + i), d, -n}) }
	}
	return ""
}

// Leaves, flags...: a copy of the triangles that looks the other way, since the renderers skip back faces.
@(private = "file")
two_sided :: proc(m: ^Mesh, first_vert, first_idx: int) {
	verts, count := len(m.pos), len(m.idx)
	off := u32(verts - first_vert)
	for i in first_vert ..< verts { append(&m.pos, m.pos[i]); append(&m.nrm, -m.nrm[i]); append(&m.uv, m.uv[i]); if m.rig != nil { append(&m.rig.skin, m.rig.skin[i]) } }
	for i := first_idx; i + 2 < count; i += 3 { append(&m.idx, m.idx[i] + off, m.idx[i + 2] + off, m.idx[i + 1] + off) }
}

@(private = "file")
gltf_image :: proc(gl: ^Gltf, texture: int) -> ^Image3 {
	t, ok := at(arr(gl.root, "textures"), texture)
	if !ok { return nil }
	index := int(num(t, "source", -1))
	if img, seen := gl.images[index]; seen { return img }
	im, found := at(arr(gl.root, "images"), index)
	if !found { return nil }
	data: []u8
	if uri := str(im, "uri"); uri != "" {
		data, _ = read_uri(gl.dir, uri)
	} else if v, vok := at(arr(gl.root, "bufferViews"), int(num(im, "bufferView", -1))); vok {
		bi, start, size := int(num(v, "buffer", -1)), int(num(v, "byteOffset")), int(num(v, "byteLength"))
		if bi >= 0 && bi < len(gl.buffers) && start >= 0 && size > 0 && start <= len(gl.buffers[bi]) - size { data = gl.buffers[bi][start:start + size] }
	}
	img := len(data) > 0 ? image3_from_bytes(data) : nil
	if img == nil { warn("a picture of the model cannot be read (PNG and JPEG work): %s", str(im, "uri") == "" ? str(im, "name") : str(im, "uri")) } else { append(&gl.mesh.images, img) }
	gl.images[index] = img
	return img
}

// ---------------- OBJ ----------------

@(private = "file")
Obj_Material :: struct { color: Vec3, image: ^Image3 }

@(private)
parse_obj :: proc(m: ^Mesh, path, text: string) -> string {
	Same :: struct { uv, nrm: i32, vert, next: int } // a vertex made from a point: one for each normal and place in the picture that it is used with
	tmp := context.temp_allocator
	pos, nrm := make([dynamic]Vec3, tmp), make([dynamic]Vec3, tmp)
	uv := make([dynamic]Vec2, tmp)
	made, last := make([dynamic]Same, tmp), make([dynamic]int, tmp) // `last`: of each point, in `made`; -1 = none
	corner, face := make([dynamic]u32, tmp), make([dynamic]Vec3, tmp)
	mats := make(map[string]Obj_Material, 8, tmp)
	part := Mesh_Part{color = {1, 1, 1}}
	first_vert := 0 // of this material: each one has its own
	bare := false   // some face had no normals

	finish :: proc(m: ^Mesh, part: ^Mesh_Part) {
		part.count = len(m.idx) - part.first
		if part.count > 0 { append(&m.parts, part^) }
		part.first = len(m.idx)
	}
	rest := text
	line_no := 0
	for line in strings.split_lines_iterator(&rest) {
		line_no += 1
		line := line
		switch next_word(&line) {
		case "v":
			v: Vec3
			if !next_numbers(line, v[:]) { return fmt.tprintf("line %d: bad vertex", line_no) }
			append(&pos, v); append(&last, -1)
		case "vn":
			v: Vec3
			if !next_numbers(line, v[:]) { return fmt.tprintf("line %d: bad normal", line_no) }
			append(&nrm, vnorm(v))
		case "vt":
			v: Vec2
			if !next_numbers(line, v[:]) { return fmt.tprintf("line %d: bad texture coordinate", line_no) }
			append(&uv, Vec2{v.x, 1 - v.y}) // OBJ counts from the bottom
		case "f":
			clear(&corner); clear(&face)
			for {
				word := next_word(&line)
				if word == "" { break }
				key, ok := obj_corner(word, {len(pos), len(uv), len(nrm)})
				if !ok { return fmt.tprintf("line %d: a face uses a point that does not exist", line_no) }
				i := last[key[0] - 1]
				for i >= 0 && (made[i].uv != i32(key[1]) || made[i].nrm != i32(key[2])) { i = made[i].next }
				if i < 0 || made[i].vert < first_vert {
					i = len(made)
					append(&made, Same{i32(key[1]), i32(key[2]), len(m.pos), last[key[0] - 1]})
					last[key[0] - 1] = i
					append(&m.pos, pos[key[0] - 1])
					append(&m.uv, key[1] > 0 ? uv[key[1] - 1] : Vec2{})
					append(&m.nrm, key[2] > 0 ? nrm[key[2] - 1] : Vec3{})
					if m.nrm[len(m.nrm) - 1] == {} { bare = true }
				}
				append(&corner, u32(made[i].vert)); append(&face, pos[key[0] - 1])
			}
			for t in face_triangles(face[:]) { append(&m.idx, corner[t[0]], corner[t[1]], corner[t[2]]) }
			if len(m.pos) > MODEL_MOST || len(m.idx) > 3 * MODEL_MOST { return "it is too large: more than 8 million points" }
		case "usemtl":
			finish(m, &part)
			first_vert = len(m.pos)
			mat, known := mats[strings.trim_space(line)]
			if !known { mat = {color = {1, 1, 1}} }
			part.color, part.image, part.cutout = mat.color, mat.image, mat.image != nil && mat.image.cutout
		case "mtllib":
			obj_materials(m, path, strings.trim_space(line), &mats)
		}
	}
	finish(m, &part)
	if bare { flat_normals(m, 0, 0) }
	return ""
}

@(private = "file")
obj_materials :: proc(m: ^Mesh, path, file: string, mats: ^map[string]Obj_Material) {
	dir := slashpath.dir(path, context.temp_allocator)
	there := model_beside(dir, file)
	data, ok := vfs_read_temp(there)
	if !ok { warn("%s: material file not found: %s", path, file); return }
	if there != "" { dir = slashpath.dir(there, context.temp_allocator) } // its pictures are named from its own folder
	rest := string(data)
	now: ^Obj_Material
	for line in strings.split_lines_iterator(&rest) {
		line := line
		what := next_word(&line)
		line = strings.trim_space(line) // a name may have spaces
		switch {
		case line == "":
		case what == "newmtl": now = map_insert(mats, line, Obj_Material{color = {1, 1, 1}})
		case now == nil:
		case what == "Kd":
			c: Vec3
			if next_numbers(line, c[:]) { now.color = c }
		case what == "map_Kd":
			name := map_name(line)
			bytes, found := read_beside(dir, name)
			if !found { bytes, found = read_beside(slashpath.dir(path, context.temp_allocator), name) } // some programs name them from the folder of the model
			img := found ? image3_from_bytes(bytes) : nil
			if img == nil { warn("%s: cannot read picture %s", path, name); continue }
			append(&m.images, img)
			now.image = img
		}
	}
}

// The name of a picture, that goes after its options and may have spaces: "-s 1 1 1 -clamp on red wall.png".
@(private = "file")
map_name :: proc(line: string) -> string {
	name := strings.trim_space(line)
	for {
		rest := name
		most := 1 // the words of the option
		switch next_word(&rest) {
		case "-o", "-s", "-t": most = 3 // from one number to three
		case "-mm":            most = 2
		case "-blendu", "-blendv", "-boost", "-texres", "-clamp", "-bm", "-imfchan", "-type", "-cc":
		case: return name
		}
		for i in 0 ..< most {
			after := rest
			word := next_word(&after)
			if _, is_number := strconv.parse_f64(word); i > 0 && !is_number { break }
			rest = after
		}
		name = strings.trim_space(rest)
	}
}

// Takes the next word of a line; "" = there are no more.
@(private = "file")
next_word :: proc(line: ^string) -> string {
	s := line^
	from := 0
	for from < len(s) && s[from] <= ' ' { from += 1 }
	to := from
	for to < len(s) && s[to] > ' ' { to += 1 }
	line^ = s[to:]
	return s[from:to]
}

@(private = "file")
next_numbers :: proc(line: string, out: []f32) -> bool {
	line := line
	for &x in out {
		v, ok := strconv.parse_f32(next_word(&line))
		if !ok || !sane(v) { return false }
		x = v
	}
	return true
}

// "3", "3/1", "3//2" or "3/1/2": a point, its place in the picture and its normal; 0 = not said. They count from 1, or from the
// last one if they are negative. False = there is no such point.
@(private = "file")
obj_corner :: proc(word: string, sizes: [3]int) -> (key: [3]int, ok: bool) {
	rest := word
	for i in 0 ..< 3 {
		end := strings.index_byte(rest, '/')
		if s := end < 0 ? rest : rest[:end]; s != "" { key[i] = strconv.parse_int(s, 10) or_return }
		if key[i] < 0 { key[i] += sizes[i] + 1; if key[i] <= 0 { return } }
		if key[i] > sizes[i] { return }
		if end < 0 { break }
		rest = rest[end + 1:]
	}
	return key, key[0] > 0
}

// A flat face as triangles. Those of a face that goes inwards somewhere (an L, an arrow) are not all from its first corner.
@(private = "file")
face_triangles :: proc(p: []Vec3) -> [][3]int {
	if len(p) < 3 { return nil }
	if len(p) > 3 {
		n: Vec3
		for a, i in p { b := p[(i + 1) % len(p)]; n += vcross(a - p[0], b - p[0]) }
		inwards := false
		for b, i in p { if vdot(vcross(b - p[(i + len(p) - 1) % len(p)], p[(i + 1) % len(p)] - b), n) < 0 { inwards = true; break } }
		if inwards { // seen from in front, and as large as triangulate() wants it
			n = vnorm(n)
			x := vnorm(vcross(n, abs(n.y) < 0.9 ? Vec3{0, 1, 0} : Vec3{1, 0, 0}))
			y := vcross(n, x)
			flat := make([]Vec2, len(p), context.temp_allocator)
			far: f32
			for &q, i in flat { q = {vdot(p[i] - p[0], x), vdot(p[i] - p[0], y)}; far = max(far, abs(q.x), abs(q.y)) }
			for &q in flat { q *= 1000 / max(far, 1e-20) }
			if tris, ok := triangulate_places(flat); ok { return tris }
		}
	}
	out := make([][3]int, len(p) - 2, context.temp_allocator)
	for &t, i in out { t = {0, i + 1, i + 2} }
	return out
}
