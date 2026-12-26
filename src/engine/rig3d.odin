package engine

import "core:fmt"
import "core:math"
import "core:strings"
import ks "../kscript"

// Animated 3D models: skeletons and moving parts of glTF files (docs/3D.md). model3d.odin reads them.
//
// A model with animations keeps a `Rig`: its nodes (bones included), the vertices as they were in the file and which nodes
// move each vertex. Every Mesh3D that plays something owns a `Pose`: a mesh with its own vertices that shares all the rest
// with the model. Renderers, shadows, picking and the editor just see another mesh. The vertices are moved by the CPU for
// both renderers, so they look the same and any phone can draw any number of bones.

Rig :: struct {
	nodes: []Rig_Node,        // same indices as in the file
	order: [dynamic]int,      // nodes to visit, parents first
	bones: [dynamic]Rig_Bone,
	skin:  [dynamic]Skin_Vtx, // per vertex
	pos, nrm: [dynamic]Vec3,  // vertices before any bone moves them
	clips: [dynamic]Clip,
	morphs: [dynamic]Rig_Morph,
}
// A shape the model can take (shape key, morph target): where each vertex goes when it is fully on. Meshes of the same model
// that use the same name (the face and the eyelashes) move together.
Rig_Morph :: struct { name: string, rest: f32, deltas: [dynamic]Morph_Delta }
Morph_Delta :: struct { vert: u32, pos, nrm: Vec3 } // only the vertices that move
Rig_Node :: struct {
	name:   string,     // "" = it has none, or it is a mesh moved by bones
	parent: int,        // -1 = none
	rest:   Local3,
	fixed:  bool,       // given as a matrix: never animated
	mat:    Mat4,
}
Rig_Bone :: struct { node: int, inv: Mat4 } // inv: from the mesh to the bone, at rest
Skin_Vtx :: struct { bone: [4]u16, weight: [4]f32 } // weights add up to 1, biggest first when there is only one
Local3 :: struct { t: Vec3, q: [4]f32, s: Vec3 }

Clip :: struct {
	name:     string,
	length:   f32, // seconds
	channels: [dynamic]Channel,
}
Channel_Path :: enum { Move, Turn, Scale, Morph }
Channel_Kind :: enum { Linear, Step, Cubic }
Channel :: struct {
	node:   int,      // Morph: which of Rig.morphs
	path:   Channel_Path,
	kind:   Channel_Kind,
	times:  []f32,    // from 0
	values: [][4]f32, // one per time; Cubic: three (slope before, value, slope after)
}

Pose :: struct {
	mesh:       Mesh,     // what is drawn: shares everything with the model but pos and nrm
	clip:       int,      // -1 = none, only morphs
	now, from:  []Local3, // nodes as shown; and as they were when this clip started
	fade, fade_len: f32,  // seconds since then / that the change lasts
	once:       bool,     // play_once
	back:       int,      // clip to go back to after it, -1 = none
	shown_time, shown_fade: f32,
	shown_clip: int,      // -2 = nothing yet
	weights, from_w: []f32, // morphs, as `now` and `from`
	extra:      []f32,    // what set_morph adds to them
	applied:    []f32,    // what `base_pos` and `base_nrm` have
	base_pos, base_nrm: []Vec3, // the vertices with the morphs, before the bones; nil until needed
	moved:      bool,     // `now` changed and the vertices have not followed yet
}

rig_free :: proc(r: ^Rig) {
	if r == nil { return }
	for c in r.clips {
		for ch in c.channels { delete(ch.times); delete(ch.values) }
		delete(c.channels); delete(c.name)
	}
	for m in r.morphs { delete(m.name); delete(m.deltas) }
	delete(r.morphs)
	for n in r.nodes { delete(n.name) }
	delete(r.nodes); delete(r.order); delete(r.bones); delete(r.skin); delete(r.pos); delete(r.nrm); delete(r.clips)
	free(r)
}

local3_matrix :: proc(l: Local3) -> Mat4 {
	x, y, z, w := l.q.x, l.q.y, l.q.z, l.q.w
	t, s := l.t, l.s
	return Mat4{
		(1 - 2 * (y * y + z * z)) * s.x, 2 * (x * y - w * z) * s.y, 2 * (x * z + w * y) * s.z, t.x,
		2 * (x * y + w * z) * s.x, (1 - 2 * (x * x + z * z)) * s.y, 2 * (y * z - w * x) * s.z, t.y,
		2 * (x * z - w * y) * s.x, 2 * (y * z + w * x) * s.y, (1 - 2 * (x * x + y * y)) * s.z, t.z,
		0, 0, 0, 1,
	}
}

@(private = "file")
quat_unit :: proc(q: [4]f32) -> [4]f32 {
	l := math.sqrt(q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w)
	return l > 1e-8 ? q / l : {0, 0, 0, 1}
}

// Turns from a to b the short way.
quat_mix :: proc(a, b: [4]f32, t: f32) -> [4]f32 {
	b := b
	d := a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w
	if d < 0 { b, d = -b, -d }
	if d > 0.9995 { return quat_unit(a + (b - a) * t) }
	angle := math.acos(d)
	return quat_unit((a * math.sin((1 - t) * angle) + b * math.sin(t * angle)) / math.sin(angle))
}

@(private = "file")
channel_at :: proc(c: ^Channel, time: f32) -> [4]f32 {
	per, mid := c.kind == .Cubic ? 3 : 1, c.kind == .Cubic ? 1 : 0
	last := len(c.times) - 1
	if !(time > c.times[0]) { return c.values[mid] }
	if time >= c.times[last] { return c.values[last * per + mid] }
	lo, hi := 0, last // times[lo] <= time < times[hi]
	for hi - lo > 1 { m := (lo + hi) / 2; if c.times[m] <= time { lo = m } else { hi = m } }
	span := c.times[hi] - c.times[lo]
	t := span > 0 ? (time - c.times[lo]) / span : 0
	a, b := c.values[lo * per + mid], c.values[hi * per + mid]
	switch c.kind {
	case .Step: return a
	case .Linear: return c.path == .Turn ? quat_mix(a, b, t) : a + (b - a) * t
	case .Cubic:
		t2, t3 := t * t, t * t * t
		return a * (2 * t3 - 3 * t2 + 1) + c.values[lo * per + 2] * ((t3 - 2 * t2 + t) * span) + b * (3 * t2 - 2 * t3) + c.values[hi * per] * ((t3 - t2) * span)
	}
	return a
}

// The nodes and the morphs of a model at a moment of a clip.
rig_sample :: proc(r: ^Rig, clip: int, time: f32, out: []Local3, weights: []f32) {
	for n, i in r.nodes { out[i] = n.rest }
	for m, i in r.morphs { weights[i] = m.rest }
	if clip < 0 { return }
	for &c in r.clips[clip].channels {
		v := channel_at(&c, time)
		switch c.path {
		case .Move: out[c.node].t = v.xyz
		case .Turn: out[c.node].q = quat_unit(v)
		case .Scale: out[c.node].s = v.xyz
		case .Morph: weights[c.node] = v.x
		}
	}
}

@(private = "file") F4 :: #simd[4]f32
@(private = "file")
Skin_Job :: struct { rig: ^Rig, bones: [][4]F4, from_pos, from_nrm, pos, nrm: []Vec3 }
@(private = "file") SKIN_BLOCK :: 64 // vertices

// The vertices of a model with its morphs.
rig_morph :: proc(r: ^Rig, weights: []f32, pos, nrm: []Vec3) {
	copy(pos, r.pos[:]); copy(nrm, r.nrm[:])
	for m, i in r.morphs {
		w := weights[i]
		if w == 0 { continue }
		#no_bounds_check for d in m.deltas { pos[d.vert] += d.pos * w; nrm[d.vert] += d.nrm * w }
	}
}

// Moves the vertices of a model (as they are in the file, or with their morphs) to where its nodes put them.
rig_skin :: proc(r: ^Rig, locals: []Local3, from_pos, from_nrm, pos, nrm: []Vec3) {
	world := make([]Mat4, len(r.nodes), context.temp_allocator)
	for &m in world { m = Mat4(1) }
	for i in r.order {
		n := &r.nodes[i]
		world[i] = n.fixed ? n.mat : local3_matrix(locals[i])
		if n.parent >= 0 { world[i] = world[n.parent] * world[i] }
	}
	job := Skin_Job{r, make([][4]F4, len(r.bones), context.temp_allocator), from_pos, from_nrm, pos, nrm}
	for b, i in r.bones {
		m := world[b.node] * b.inv
		for c in 0 ..< 4 { job.bones[i][c] = F4{m[0, c], m[1, c], m[2, c], 0} }
	}
	blocks := (len(pos) + SKIN_BLOCK - 1) / SKIN_BLOCK
	if len(pos) < 2000 { skin_blocks(&job, 0, blocks) } else { parallel_rows(blocks, rawptr(&job), skin_blocks) }
}

@(private = "file")
skin_blocks :: proc(data: rawptr, b0, b1: int) {
	job := cast(^Skin_Job)data
	r := job.rig
	xyz :: #force_inline proc(v: F4) -> Vec3 { return (transmute([4]f32)v).xyz }
	#no_bounds_check for i in b0 * SKIN_BLOCK ..< min(b1 * SKIN_BLOCK, len(job.pos)) {
		s := &r.skin[i]
		m := job.bones[s.bone[0]]
		if s.weight[0] < 1 {
			for &c in m { c *= F4(s.weight[0]) }
			for k in 1 ..< 4 {
				if s.weight[k] == 0 { continue }
				b, w := &job.bones[s.bone[k]], F4(s.weight[k])
				for c in 0 ..< 4 { m[c] += b[c] * w }
			}
		}
		p, n := job.from_pos[i], job.from_nrm[i]
		job.pos[i] = xyz(m[0] * F4(p.x) + m[1] * F4(p.y) + m[2] * F4(p.z) + m[3])
		// normals go with the inverse transpose, so that squashed parts are lit well
		x, y, z := xyz(m[0]), xyz(m[1]), xyz(m[2])
		nx := vcross(y, z)
		q := vnorm(nx * n.x + vcross(z, x) * n.y + vcross(x, y) * n.z)
		job.nrm[i] = vdot(x, nx) < 0 ? -q : q
	}
}

// The clip called `name`. "Armature|Walk" is also found as "Walk", since Blender adds the first part. -1 = none.
clip_find :: proc(m: ^Mesh, name: string) -> int {
	if m == nil || m.rig == nil { return -1 }
	for c, i in m.rig.clips { if c.name == name { return i } }
	for c, i in m.rig.clips { if strings.equal_fold(c.name[strings.last_index_byte(c.name, '|') + 1:], name) { return i } }
	return -1
}

clip_names :: proc(m: ^Mesh) -> string {
	if m == nil || m.rig == nil { return "none" }
	sb := strings.builder_make(context.temp_allocator)
	for c, i in m.rig.clips { if i > 0 { strings.write_string(&sb, ", ") }; strings.write_string(&sb, c.name) }
	return strings.to_string(sb)
}

@(private = "file")
set_animation_name :: proc(n: ^Node, name: string) {
	if n.animation == name { return }
	old := n.animation
	n.animation = strings.clone(name) // `name` may be part of the old one
	if len(old) > 0 { delete(old) }
}

pose_free :: proc(n: ^Node) {
	p := n.pose
	if p == nil { return }
	n.pose = nil
	gl_pose_free(&p.mesh)
	delete(p.mesh.pos); delete(p.mesh.nrm)
	delete(p.now); delete(p.from)
	delete(p.weights); delete(p.from_w); delete(p.extra); delete(p.applied); delete(p.base_pos); delete(p.base_nrm)
	free(p)
}

// Starts a clip of the model of a Mesh3D, changing to it in `fade` seconds. "" = back to rest. False = there is no such clip.
// Without a model the name is kept for when there is one.
mesh_play :: proc(n: ^Node, name: string, fade: f32, restart := true) -> bool {
	if name == "" || n.model == nil {
		pose_free(n)
		if len(n.morph_values) > 0 { pose_for_morphs(n) }
		set_animation_name(n, name)
		n.playing, n.anim_time = name != "", 0
		return true
	}
	clip := clip_find(n.model, name)
	if clip < 0 { return false }
	pose_start(n, clip, fade, restart)
	return true
}

@(private = "file")
pose_make :: proc(n: ^Node) -> ^Pose {
	rig := n.model.rig
	p := new(Pose)
	p.mesh = n.model^
	p.mesh.base, p.mesh.gpu = n.model, {}
	p.mesh.pos, p.mesh.nrm = make([dynamic]Vec3, len(rig.pos)), make([dynamic]Vec3, len(rig.pos))
	p.now, p.from = make([]Local3, len(rig.nodes)), make([]Local3, len(rig.nodes))
	k := len(rig.morphs)
	p.weights, p.from_w, p.extra, p.applied = make([]f32, k), make([]f32, k), make([]f32, k), make([]f32, k)
	for v in n.morph_values { if i := morph_find(n.model, v.name); i >= 0 { p.extra[i] = v.value } }
	p.clip, p.shown_clip, p.back = -1, -2, -1
	n.pose = p
	return p
}

// A model that no clip moves still needs its own vertices when set_morph has changed something.
@(private = "file")
pose_for_morphs :: proc(n: ^Node) {
	if n.pose != nil || n.model == nil || n.model.rig == nil { return }
	for v in n.morph_values { if v.value != 0 && morph_find(n.model, v.name) >= 0 { pose_make(n); return } }
}

@(private = "file")
pose_start :: proc(n: ^Node, clip: int, fade: f32, restart: bool) {
	rig := n.model.rig
	if p := n.pose; p != nil && p.clip >= 0 {
		if p.clip == clip && n.playing && !restart { return }
		pose_nodes(n) // from what is seen now
		copy(p.from, p.now); copy(p.from_w, p.weights)
		p.fade, p.fade_len = 0, max(fade, 0)
	} else if p == nil { pose_make(n) }
	n.pose.clip, n.pose.once, n.pose.back = clip, false, -1
	n.pose.shown_clip = -2
	n.anim_time = n.play_speed < 0 ? rig.clips[clip].length : 0
	n.playing = true
	set_animation_name(n, rig.clips[clip].name)
}

// Plays a clip one time and goes back to the one that was playing.
mesh_play_once :: proc(n: ^Node, name: string, fade: f32) -> bool {
	clip := clip_find(n.model, name)
	if clip < 0 { return false }
	back := -1
	if p := n.pose; p != nil { back = p.once ? p.back : (n.playing ? p.clip : -1) }
	pose_start(n, clip, fade, true)
	n.pose.once, n.pose.back = true, back
	return true
}

// After the model of a node changes: its animation starts again if the new one has it.
mesh_replay :: proc(n: ^Node) {
	pose_free(n)
	if n.model != nil {
		for v in n.morph_values { if v.value != 0 && morph_find(n.model, v.name) < 0 { fmt.eprintfln("warning: %s: the model %s has no morph \"%s\" (it has: %s)", n.name, n.model_path, v.name, morph_names(n.model)) } }
		pose_for_morphs(n)
	}
	if n.animation == "" || n.model == nil { return }
	playing := n.playing
	if !mesh_play(n, strings.clone(n.animation, context.temp_allocator), 0) {
		fmt.eprintfln("warning: %s: the model %s has no animation \"%s\" (it has: %s)", n.name, n.model_path, n.animation, clip_names(n.model))
	}
	n.playing = playing
}

// Moves the clock of a Mesh3D. True = its animation has just ended.
mesh_animation_step :: proc(n: ^Node, dt: f32) -> bool {
	p := n.pose
	if p == nil || p.clip < 0 { return false }
	p.fade = min(p.fade + dt, p.fade_len)
	if !n.playing { return false }
	length := n.model.rig.clips[p.clip].length
	n.anim_time += dt * n.play_speed
	if n.anim_time >= 0 && n.anim_time < length { return false }
	if n.loop_anim && !p.once {
		n.anim_time = length > 0 ? n.anim_time - math.floor(n.anim_time / length) * length : 0
		return false
	}
	n.anim_time = clamp(n.anim_time, 0, length)
	if p.once && p.back >= 0 { pose_start(n, p.back, n.blend, true) } else { p.once, n.playing = false, false }
	return true
}

// Puts the nodes of the model (bones included) where they belong right now, if something changed.
pose_nodes :: proc(n: ^Node) {
	p := n.pose
	if p.shown_clip == p.clip && p.shown_time == n.anim_time && p.shown_fade == p.fade { return }
	rig := n.model.rig
	rig_sample(rig, p.clip, n.anim_time, p.now, p.weights)
	if p.fade < p.fade_len {
		t := p.fade / p.fade_len
		t = t * t * (3 - 2 * t)
		for &l, i in p.now {
			f := p.from[i]
			l = Local3{f.t + (l.t - f.t) * t, quat_mix(f.q, l.q, t), f.s + (l.s - f.s) * t}
		}
		for &w, i in p.weights { w = p.from_w[i] + (w - p.from_w[i]) * t }
	}
	p.moved = true
	p.shown_clip, p.shown_time, p.shown_fade = p.clip, n.anim_time, p.fade
}

// The same for the vertices.
pose_update :: proc(n: ^Node) {
	pose_nodes(n)
	p := n.pose
	if !p.moved { return }
	p.moved = false
	rig := n.model.rig
	pos, nrm := rig.pos[:], rig.nrm[:]
	any, changed := false, p.base_pos == nil
	for w, i in p.weights {
		v := clamp(w + p.extra[i], -MORPH_MAX, MORPH_MAX)
		if v != p.applied[i] { p.applied[i] = v; changed = true }
		if v != 0 { any = true }
	}
	if any {
		if p.base_pos == nil { p.base_pos, p.base_nrm = make([]Vec3, len(pos)), make([]Vec3, len(pos)) }
		if changed { rig_morph(rig, p.applied, p.base_pos, p.base_nrm) }
		pos, nrm = p.base_pos, p.base_nrm
	}
	rig_skin(rig, p.now, pos, nrm, p.mesh.pos[:], p.mesh.nrm[:])
	p.mesh.lo, p.mesh.hi = p.mesh.pos[0], p.mesh.pos[0]
	for v in p.mesh.pos { for i in 0 ..< 3 { p.mesh.lo[i], p.mesh.hi[i] = min(p.mesh.lo[i], v[i]), max(p.mesh.hi[i], v[i]) } }
	p.mesh.moved = true
}

// ---------------- morphs ----------------

MORPH_MAX :: 10 // how far beyond its full shape a morph can go
Morph_Value :: struct { name: string, value: f32 }

// The morph called `name`, in any case. -1 = none.
morph_find :: proc(m: ^Mesh, name: string) -> int {
	if m == nil || m.rig == nil { return -1 }
	for q, i in m.rig.morphs { if q.name == name { return i } }
	for q, i in m.rig.morphs { if strings.equal_fold(q.name, name) { return i } }
	return -1
}

morph_names :: proc(m: ^Mesh) -> string {
	if m == nil || m.rig == nil || len(m.rig.morphs) == 0 { return "none" }
	sb := strings.builder_make(context.temp_allocator)
	for q, i in m.rig.morphs { if i > 0 { strings.write_string(&sb, ", ") }; strings.write_string(&sb, q.name) }
	return strings.to_string(sb)
}

// What set_morph gave it: animations and the model itself go apart. ok = false: nobody knows that name.
node_get_morph :: proc(n: ^Node, name: string) -> (value: f32, ok: bool) {
	i := morph_find(n.model, name)
	key := i >= 0 ? n.model.rig.morphs[i].name : name
	for v in n.morph_values { if v.name == key { return v.value, true } }
	return 0, i >= 0
}

// False = the model has no such morph. The value is kept by name, for when the model changes.
node_set_morph :: proc(n: ^Node, name: string, value: f32) -> bool {
	i := morph_find(n.model, name)
	key := i >= 0 ? n.model.rig.morphs[i].name : name
	value := value
	value = value == value ? clamp(value, -MORPH_MAX, MORPH_MAX) : 0
	found := false
	for &v in n.morph_values { if v.name == key { v.value = value; found = true; break } }
	if !found && value != 0 { append(&n.morph_values, Morph_Value{strings.clone(key), value}) }
	if i < 0 { return n.model == nil }
	if p := n.pose; p == nil { pose_for_morphs(n) } else if p.extra[i] != value { p.extra[i], p.moved = value, true }
	return true
}

// ---------------- things that hang from a bone ----------------

// The bone called `name`; also without the "mixamorig:" that some programs add, and in any case. -1 = none.
bone_find :: proc(m: ^Mesh, name: string) -> int {
	if m == nil || m.rig == nil || name == "" { return -1 }
	for n, i in m.rig.nodes { if n.name == name { return i } }
	for n, i in m.rig.nodes { if n.name != "" && strings.equal_fold(n.name[strings.last_index_byte(n.name, ':') + 1:], name) { return i } }
	return -1
}

// In the order of the skeleton, parents first.
bone_names :: proc(m: ^Mesh) -> []string {
	out := make([dynamic]string, context.temp_allocator)
	if m != nil && m.rig != nil { for i in m.rig.order { if s := m.rig.nodes[i].name; s != "" { append(&out, s) } } }
	return out[:]
}

node_set_bone :: proc(n: ^Node, name: string) {
	n.bone_seen = 0
	if n.bone == name { return }
	old := n.bone
	n.bone = strings.clone(name)
	if len(old) > 0 { delete(old) }
}

// Where a node of the model is, in the space of the model. locals = nil: at rest.
@(private = "file")
rig_node_matrix :: proc(r: ^Rig, id: int, locals: []Local3) -> Mat4 {
	m := Mat4(1)
	for i := id; i >= 0; i = r.nodes[i].parent {
		n := &r.nodes[i]
		m = (n.fixed ? n.mat : local3_matrix(locals != nil ? locals[i] : n.rest)) * m
	}
	return m
}

// Only the turn of a matrix: no scale, no slant.
@(private = "file")
turn_of :: proc(m: Mat4) -> Mat4 {
	x := vnorm(mat_col(m, 0))
	y := mat_col(m, 1)
	y = vnorm(y - x * vdot(x, y))
	if x == {} || y == {} { return Mat4(1) } // squashed flat
	z := vcross(x, y)
	return Mat4{x.x, y.x, z.x, 0, x.y, y.y, z.y, 0, x.z, y.z, z.z, 0, 0, 0, 0, 1}
}

// From a node to the Mesh3D that holds it, for a node with `bone`. The turn is what the bone has turned since rest, so that
// with rotation = 0 a hat sits straight whatever the axes of the bone are. Sizes are not inherited: many programs export
// skeletons at 1/100, and a sword should not depend on that. ok = false: there is no such bone (said once).
bone_matrix :: proc(n: ^Node) -> (m: Mat4, ok: bool) {
	p := n.parent
	if p == nil || p.kind != .Mesh3D || p.model == nil { return Mat4(1), false }
	if n.bone_seen != p.model.id || n.bone_seen == 0 {
		n.bone_seen, n.bone_id = p.model.id, bone_find(p.model, n.bone)
		if n.bone_id < 0 {
			names := bone_names(p.model)
			fmt.eprintfln("warning: %s: %s has no bone \"%s\" (it has: %s)", n.name, p.model_path, n.bone, len(names) > 0 ? strings.join(names, ", ", context.temp_allocator) : "none")
		} else {
			t := turn_of(rig_node_matrix(p.model.rig, n.bone_id, nil))
			n.bone_turn = Mat4(1)
			for r in 0 ..< 3 { for c in 0 ..< 3 { n.bone_turn[r, c] = t[c, r] } }
		}
	}
	if n.bone_id < 0 { return Mat4(1), false }
	locals: []Local3
	if p.pose != nil { pose_nodes(p); locals = p.pose.now }
	b := rig_node_matrix(p.model.rig, n.bone_id, locals)
	m = turn_of(b) * n.bone_turn
	at := mat_col(b, 3) * p.size3
	m[0, 3], m[1, 3], m[2, 3] = at.x, at.y, at.z
	return m, true
}

// ---------------- KScript ----------------

@(private)
mesh_anim_get :: proc(n: ^Node, name: string) -> (ks.Value, bool) {
	if strings.has_prefix(name, "morph.") { // for scenes and tweens: Game.tween(face, "morph.smile", 1.0, 0.3)
		v, ok := node_get_morph(n, name[6:])
		return f64(v), ok
	}
	switch name {
	case "animation": return n.animation, true
	case "morphs":
		a := ks.new_array()
		if n.model != nil && n.model.rig != nil { for m in n.model.rig.morphs { append(&a.items, ks.Value(ks.gc_string(strings.clone(m.name)))) } }
		return a, true
	case "animations":
		a := ks.new_array()
		if n.model != nil && n.model.rig != nil { for c in n.model.rig.clips { append(&a.items, ks.Value(c.name)) } }
		return a, true
	case "bones":
		a := ks.new_array()
		for b in bone_names(n.model) { append(&a.items, ks.Value(ks.gc_string(b))) }
		return a, true
	case "playing": return n.playing, true
	case "loop": return n.loop_anim, true
	case "play_speed": return f64(n.play_speed), true
	case "blend": return f64(n.blend), true
	case "animation_time": return f64(n.anim_time), true
	case "animation_length": return n.pose != nil && n.pose.clip >= 0 ? f64(n.model.rig.clips[n.pose.clip].length) : 0.0, true
	case "animation_finished":
		if n.sig_finished == nil { n.sig_finished = ks.new_signal("animation_finished") }
		return n.sig_finished, true
	}
	return nil, false
}

@(private)
mesh_anim_set :: proc(n: ^Node, name: string, v: ks.Value) -> bool {
	if strings.has_prefix(name, "morph.") {
		f, ok := ks.to_f64(v)
		if ok && !node_set_morph(n, name[6:], f32(f)) { fmt.eprintfln("warning: %s: no morph \"%s\" in %s (it has: %s)", n.name, name[6:], n.model_path, morph_names(n.model)) }
		return ok
	}
	switch name {
	case "animation":
		if s, ok := v.(string); ok {
			if n.pose != nil && n.pose.clip >= 0 && n.playing && !n.pose.once && clip_find(n.model, s) == n.pose.clip { return true } // already on it
			if !mesh_play(n, s, n.blend) { fmt.eprintfln("%s: no animation \"%s\" in %s (it has: %s)", n.name, s, n.model_path, clip_names(n.model)) }
			return true
		}
	case "playing": if b, ok := v.(bool); ok { n.playing = b; return true }
	case "loop": if b, ok := v.(bool); ok { n.loop_anim = b; return true }
	case "play_speed": if f, ok := ks.to_f64(v); ok { n.play_speed = f32(f); return true }
	case "blend": if f, ok := ks.to_f64(v); ok && f >= 0 { n.blend = f32(f); return true }
	case "animation_time": if f, ok := ks.to_f64(v); ok && f >= 0 { n.anim_time = n.pose != nil && n.pose.clip >= 0 ? min(f32(f), n.model.rig.clips[n.pose.clip].length) : 0; return true }
	}
	return false
}

@(private)
mesh_anim_call :: proc(it: ^ks.Interp, n: ^Node, name: string, args: []ks.Value) -> (ks.Value, bool) {
	switch name {
	case "play", "play_once": // play(name, blend = self.blend)
		if len(args) > 2 { return nil, false }
		clip, fade := n.animation, n.blend
		if len(args) >= 1 { s, ok := args[0].(string); if !ok { return nil, false }; clip = s }
		if len(args) == 2 { f, ok := ks.to_f64(args[1]); if !ok || f < 0 { return nil, false }; fade = f32(f) }
		ok := true
		if name == "play_once" { ok = mesh_play_once(n, clip, fade) } else if n.pose != nil && n.pose.once && len(args) > 0 { // comes after it
			next := clip_find(n.model, clip)
			if next >= 0 { n.pose.back = next } else { ok = false }
		} else { ok = mesh_play(n, clip, fade, len(args) == 0) }
		if !ok { ks.rt_error(it, 0, "no animation '%s' in %s (it has: %s)", clip, n.model_path == "" ? "a Mesh3D without model" : n.model_path, clip_names(n.model)) }
		return nil, true
	case "set_morph": // set_morph(name, value): 0 = as it was, 1 = all the way
		if len(args) != 2 { return nil, false }
		s, ok1 := args[0].(string)
		f, ok2 := ks.to_f64(args[1])
		if !ok1 || !ok2 { return nil, false }
		if !node_set_morph(n, s, f32(f)) { ks.rt_error(it, 0, "no morph '%s' in %s (it has: %s)", s, n.model_path, morph_names(n.model)) }
		return nil, true
	case "get_morph":
		if len(args) != 1 { return nil, false }
		s, ok := args[0].(string)
		if !ok { return nil, false }
		f, _ := node_get_morph(n, s)
		return f64(f), true
	case "stop": // stays as it is; animation = "" goes back to rest
		n.playing = false
		if n.pose != nil { n.pose.once = false }
		return nil, true
	}
	return nil, false
}
