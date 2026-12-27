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
	gl:     u32,         // OpenGL texture, made on first use (render_gl.odin)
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
		lv := Image_Level{w = max(up.w / 2, 1), h = max(up.h / 2, 1)}
		lv.px = make([]u32, lv.w * lv.h)
		for y in 0 ..< lv.h {
			for x in 0 ..< lv.w {
				x0, y0 := min(x * 2, up.w - 1), min(y * 2, up.h - 1)
				x1, y1 := min(x0 + 1, up.w - 1), min(y0 + 1, up.h - 1)
				four := [4]u32{up.px[y0 * up.w + x0], up.px[y0 * up.w + x1], up.px[y1 * up.w + x0], up.px[y1 * up.w + x1]}
				out: u32
				for shift in ([4]uint{0, 8, 16, 24}) {
					sum: u32 = 2
					for p in four { sum += (p >> shift) & 255 }
					out |= (sum / 4) << shift
				}
				lv.px[y * lv.w + x] = out
			}
		}
		append(&img.levels, lv)
	}
	return img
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
	if err != "" { mesh_free(m); return nil, err }
	mesh_finish(m)
	return m, ""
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
@(private = "file")
floats :: proc(a: json.Array, out: []f32) -> bool {
	if len(a) < len(out) { return false }
	for i in 0 ..< len(out) {
		#partial switch v in a[i] {
		case json.Integer: out[i] = f32(v)
		case json.Float: out[i] = f32(v)
		case: return false
		}
	}
	return true
}

@(private = "file")
u32_at :: proc(d: []u8, i: int) -> u32 { return u32(d[i]) | u32(d[i + 1]) << 8 | u32(d[i + 2]) << 16 | u32(d[i + 3]) << 24 }

// Bytes behind a uri: data:...;base64,... or a file next to the model.
@(private = "file")
read_uri :: proc(dir, uri: string) -> ([]u8, bool) {
	if strings.has_prefix(uri, "data:") {
		i := strings.index(uri, ";base64,")
		if i < 0 { return nil, false }
		data, err := base64.decode(uri[i + 8:], allocator = context.temp_allocator)
		return data, err == nil
	}
	name, _ := strings.replace_all(uri, "%20", " ", context.temp_allocator)
	return vfs_read_temp(slashpath.join({dir, name}, context.temp_allocator))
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
	val, jerr := json.parse(text, parse_integers = true, allocator = context.temp_allocator)
	root, is_obj := val.(json.Object)
	if jerr != nil || !is_obj { return "it is not a valid glTF file" }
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

	ident := Mat4(1)
	scenes := arr(root, "scenes")
	if scene, ok := at(scenes, int(num(root, "scene"))); ok {
		for n in arr(scene, "nodes") { if i, is_int := n.(json.Integer); is_int { if e := gltf_node(&gl, int(i), ident, -1, 0); e != "" { return e } } }
	} else {
		nodes := arr(root, "nodes") // no scene: start at the nodes that are nobody's child
		child := make([]bool, len(nodes), context.temp_allocator)
		for i in 0 ..< len(nodes) { n, _ := at(nodes, i); for c in arr(n, "children") { if k, is_int := c.(json.Integer); is_int && k >= 0 && int(k) < len(child) { child[k] = true } } }
		for i in 0 ..< len(nodes) { if !child[i] { if e := gltf_node(&gl, i, ident, -1, 0); e != "" { return e } } }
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

@(private = "file")
gltf_node :: proc(gl: ^Gltf, index: int, parent: Mat4, parent_index: int, depth: int) -> string {
	n, ok := at(arr(gl.root, "nodes"), index)
	if !ok || depth > 256 || gl.seen[index] { return "" }
	gl.seen[index] = true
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
	world := parent * local
	if r := gl.mesh.rig; r != nil {
		r.nodes[index] = {parent = parent_index, rest = rest, fixed = fixed, mat = local}
		append(&r.order, index)
		_, skinned := n["skin"]
		if name := str(n, "name"); name != "" && !skinned { r.nodes[index].name = strings.clone(name) } // a skinned mesh is not a bone
	}
	if _, has := n["mesh"]; has {
		if msh, found := at(arr(gl.root, "meshes"), int(num(n, "mesh", -1))); found {
			skin := Skin{}
			if gl.mesh.rig != nil {
				if skin, ok = gltf_skin(gl, int(num(n, "skin", -1)), index); !ok { return "its skeleton does not add up (damaged file?)" }
			}
			morphs := gltf_morphs(gl, msh, n)
			if morphs != nil { gl.morphs[index] = morphs }
			prims := arr(msh, "primitives")
			for i in 0 ..< len(prims) { if p, pok := at(prims, i); pok { if e := gltf_primitive(gl, p, world, skin, morphs); e != "" { return e } } }
		}
	}
	for c in arr(n, "children") { if i, is_int := c.(json.Integer); is_int { if e := gltf_node(gl, int(i), world, index, depth + 1); e != "" { return e } } }
	return ""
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
				}
				start, end = min(start, read_f32(&times, 0, 0)), max(end, read_f32(&times, times.count - 1, 0))
				continue
			}
			if times.comps != 1 || values.comps != (c.path == .Turn ? 4 : 3) || values.count < times.count * per { return "its animations do not add up (damaged file?)" }
			c.times, c.values = make([]f32, times.count), make([][4]f32, times.count * per)
			for &t, k in c.times { t = read_f32(&times, k, 0) }
			for &v, k in c.values { for m in 0 ..< values.comps { v[m] = read_f32(&values, k, m) } }
			append(&clip.channels, c)
			start, end = min(start, c.times[0]), max(end, c.times[times.count - 1])
		}
		if len(clip.channels) == 0 { continue }
		for c in clip.channels { for &t in c.times { t -= start } } // many programs start at frame 1: that would be a pause
		clip.length = max(end - start, 0)
	}
	return ""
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
	if mode != 4 { return mode < 4 ? "" : "it uses triangle strips or fans, which Nuvia does not read" } // points and lines: skipped
	m := gl.mesh
	world := m.rig != nil ? Mat4(1) : node_world // with a rig, the bones place the vertices
	attrs := obj(p, "attributes")
	pos, err := accessor(gl, int(num(attrs, "POSITION", -1)))
	if err != "" { return err }
	if pos.comps != 3 { return "its positions are not 3D" }
	first_vert, first_idx := len(m.pos), len(m.idx)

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
			}
		}
	}
	if _, has := attrs["TEXCOORD_0"]; has {
		a, e := accessor(gl, int(num(attrs, "TEXCOORD_0", -1)))
		if e != "" { return e }
		if a.count >= pos.count && a.comps == 2 { for i in 0 ..< pos.count { m.uv[first_vert + i] = {read_f32(&a, i, 0), read_f32(&a, i, 1)} } }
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
	if _, has := p["indices"]; has {
		a, e := accessor(gl, int(num(p, "indices", -1)))
		if e != "" { return e }
		for i := 0; i + 2 < a.count; i += 3 {
			t := [3]u32{read_index(&a, i), read_index(&a, i + 1), read_index(&a, i + 2)}
			if int(t[0]) >= pos.count || int(t[1]) >= pos.count || int(t[2]) >= pos.count { return "its data does not add up (damaged file?)" }
			if mirrored { t[1], t[2] = t[2], t[1] }
			append(&m.idx, u32(first_vert) + t[0], u32(first_vert) + t[1], u32(first_vert) + t[2])
		}
	} else {
		for i := 0; i + 2 < pos.count; i += 3 { b := u32(first_vert + i); append(&m.idx, b, b + (mirrored ? 2 : 1), b + (mirrored ? 1 : 2)) }
	}
	origin := make([dynamic]u32, context.temp_allocator)
	if !has_normals { flat_normals(m, first_vert, first_idx, &origin) }
	verts, corners, flipped := len(m.pos) - first_vert, len(m.idx), false
	if m.rig != nil && skin.count == 0 { // mirrored by its bone: the triangles turn around
		x, y, z := mat_col(node_world, 0), mat_col(node_world, 1), mat_col(node_world, 2)
		if vdot(x, vcross(y, z)) < 0 { flipped = true; for i := first_idx; i + 2 < len(m.idx); i += 3 { m.idx[i + 1], m.idx[i + 2] = m.idx[i + 2], m.idx[i + 1] } }
	}

	part := Mesh_Part{first = first_idx, color = {1, 1, 1}}
	mode_name := ""
	if mat, found := at(arr(gl.root, "materials"), int(num(p, "material", -1))); found {
		mode_name = str(mat, "alphaMode")
		pbr := obj(mat, "pbrMetallicRoughness")
		c: [3]f32
		if floats(arr(pbr, "baseColorFactor"), c[:]) { part.color = {to_screen(c.r), to_screen(c.g), to_screen(c.b)} }
		if tex, has := pbr["baseColorTexture"].(json.Object); has {
			part.image = gltf_image(gl, int(num(tex, "index", -1)))
			if tt := obj(obj(tex, "extensions"), "KHR_texture_transform"); tt != nil {
				off, sc := [2]f32{}, [2]f32{1, 1}
				floats(arr(tt, "offset"), off[:]); floats(arr(tt, "scale"), sc[:])
				for i in first_vert ..< len(m.uv) { m.uv[i] = m.uv[i] * sc + off }
			}
		}
		if both, _ := mat["doubleSided"].(json.Boolean); both { two_sided(m, first_vert, first_idx) }
	}
	targets := arr(p, "targets")
	for id, k in morphs {
		target, found := at(targets, k)
		if !found { continue }
		if e := gltf_target(gl, target, &m.rig.morphs[id], pos.count, first_vert, verts, m.idx[first_idx:corners], origin[:], flipped); e != "" { return e }
	}
	part.count = len(m.idx) - first_idx
	part.cutout = part.image != nil && part.image.cutout && (mode_name == "MASK" || mode_name == "BLEND")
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
		return ""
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

@(private)
parse_obj :: proc(m: ^Mesh, path, text: string) -> string {
	Mtl :: struct { color: Vec3, image: ^Image3 }
	tmp := context.temp_allocator
	pos, nrm := make([dynamic]Vec3, tmp), make([dynamic]Vec3, tmp)
	uv := make([dynamic]Vec2, tmp)
	mats := make(map[string]Mtl, 8, tmp)
	seen := make(map[[3]int]u32, 64, tmp) // v/vt/vn -> vertex
	part := Mesh_Part{color = {1, 1, 1}}
	bare := false // some face had no normals

	nums :: proc(f: []string, out: []f32) -> bool {
		if len(f) < len(out) + 1 { return false }
		for i in 0 ..< len(out) { v, ok := strconv.parse_f32(f[i + 1]); if !ok { return false }; out[i] = v }
		return true
	}
	finish :: proc(m: ^Mesh, part: ^Mesh_Part) {
		part.count = len(m.idx) - part.first
		if part.count > 0 { append(&m.parts, part^) }
		part.first = len(m.idx)
	}
	rest := text
	line_no := 0
	for line in strings.split_lines_iterator(&rest) {
		line_no += 1
		f := strings.fields(line, tmp)
		if len(f) == 0 { continue }
		switch f[0] {
		case "v": v: Vec3; if !nums(f, v[:]) { return fmt.tprintf("line %d: bad vertex", line_no) }; append(&pos, v)
		case "vn": v: Vec3; if !nums(f, v[:]) { return fmt.tprintf("line %d: bad normal", line_no) }; append(&nrm, v)
		case "vt": v: Vec2; if !nums(f, v[:]) { return fmt.tprintf("line %d: bad texture coordinate", line_no) }; append(&uv, Vec2{v.x, 1 - v.y}) // OBJ counts from the bottom
		case "f":
			if len(f) < 4 { continue }
			corner := make([dynamic]u32, tmp)
			for w in f[1:] {
				key := [3]int{0, 0, 0} // 1-based, 0 = none
				k := 0
				ws := w
				for s in strings.split_iterator(&ws, "/") {
					if k < 3 && s != "" { key[k], _ = strconv.parse_int(s) }
					k += 1
				}
				sizes := [3]int{len(pos), len(uv), len(nrm)}
				for i in 0 ..< 3 {
					if key[i] < 0 { key[i] += sizes[i] + 1 } // counted from the end
					if key[i] < 0 || key[i] > sizes[i] || (i == 0 && key[i] == 0) { return fmt.tprintf("line %d: a face uses a point that does not exist", line_no) }
				}
				id, have := seen[key]
				if !have {
					id = u32(len(m.pos))
					append(&m.pos, pos[key[0] - 1])
					append(&m.uv, key[1] > 0 ? uv[key[1] - 1] : Vec2{})
					append(&m.nrm, key[2] > 0 ? vnorm(nrm[key[2] - 1]) : Vec3{})
					if key[2] == 0 { bare = true }
					seen[key] = id
				}
				append(&corner, id)
			}
			for i in 1 ..< len(corner) - 1 { append(&m.idx, corner[0], corner[i], corner[i + 1]) }
		case "usemtl":
			finish(m, &part)
			clear(&seen) // every part has its own vertices
			part.color, part.image, part.cutout = {1, 1, 1}, nil, false
			if len(f) > 1 { if mt, ok := mats[f[1]]; ok { part.color, part.image, part.cutout = mt.color, mt.image, mt.image != nil && mt.image.cutout } }
		case "mtllib":
			dir := slashpath.dir(path, tmp)
			file := strings.trim_space(line[strings.index(line, "mtllib") + 6:])
			mtl, ok := vfs_read_temp(slashpath.join({dir, file}, tmp))
			if !ok { warn("%s: material file not found: %s", path, file); continue }
			name := ""
			mrest := string(mtl)
			for ml in strings.split_lines_iterator(&mrest) {
				mf := strings.fields(ml, tmp)
				if len(mf) < 2 { continue }
				switch mf[0] {
				case "newmtl": name = mf[1]; mats[name] = {color = {1, 1, 1}}
				case "Kd": c: Vec3; if nums(mf, c[:]) { mt := mats[name]; mt.color = c; mats[name] = mt }
				case "map_Kd":
					img_path := slashpath.join({dir, mf[len(mf) - 1]}, tmp)
					data, dok := vfs_read_temp(img_path)
					img := dok ? image3_from_bytes(data) : nil
					if img == nil { warn("%s: cannot read picture %s", path, img_path); continue }
					append(&m.images, img)
					mt := mats[name]; mt.image = img; mats[name] = mt
				}
			}
		}
	}
	finish(m, &part)
	if bare { flat_normals(m, 0, 0) }
	return ""
}
