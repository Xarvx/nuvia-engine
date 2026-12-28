package engine

import "core:math"
import "core:strconv"
import "core:strings"
import ks "../kscript"

// ---------------- AnimatedSprite2D ----------------
// A sprite sheet (hframes x vframes cells, row-major). Named animations are frame ranges:
//   animations = "idle:0-3,run:4-9"     (a single number "jump:10" is a one-frame range)

is_sprite :: proc(n: ^Node) -> bool { return n.kind == .Sprite2D || n.kind == .AnimatedSprite2D }

frame_count :: proc(n: ^Node) -> int { return max(n.hframes, 1) * max(n.vframes, 1) }

// size of one cell (or of the whole texture for a plain Sprite2D)
sprite_cell_size :: proc(n: ^Node) -> Vec2 {
	if n.texture == nil { return n.size != {} ? n.size : {32, 32} }
	if n.size != {} { return n.size }
	if n.kind == .AnimatedSprite2D { return n.texture.size / Vec2{f32(max(n.hframes, 1)), f32(max(n.vframes, 1))} }
	return n.texture.size
}

// Where the current frame is in the picture, from its top left corner to the opposite one.
sprite_uv :: proc(n: ^Node) -> [2]Vec2 {
	if n.kind != .AnimatedSprite2D { return {{0, 0}, {1, 1}} }
	h, v := max(n.hframes, 1), max(n.vframes, 1)
	return sheet_part(clamp(n.frame, 0, h * v - 1), h, v)
}

// The part of a sheet that one of its pictures takes. Where it ends is divided, not added up: 6/7 + 1/7 goes a hair past the picture, and
// when one corner is out of it SDL does not draw that one, nor any of those that go with it.
sheet_part :: proc(frame, cols, rows: int) -> [2]Vec2 {
	at, all := Vec2{f32(frame % cols), f32(frame / cols)}, Vec2{f32(cols), f32(rows)}
	return {at / all, (at + 1) / all}
}

// The frames of one entry of `animations`: "run:4-9", or "jump:10" for a single one.
@(private = "file")
anim_entry :: proc(entry: string) -> (name: string, from, to: int, ok: bool) {
	colon := strings.index_byte(entry, ':')
	if colon < 0 { return }
	name = strings.trim_space(entry[:colon])
	frames := strings.trim_space(entry[colon + 1:])
	dash := strings.index_byte(frames, '-')
	from, ok = strconv.parse_int(strings.trim_space(dash < 0 ? frames : frames[:dash]), 10)
	to = from
	if ok && dash >= 0 { to, ok = strconv.parse_int(strings.trim_space(frames[dash + 1:]), 10) }
	ok &&= name != "" && from >= 0 && to >= from
	return
}

// The frames of an animation, inside the sheet. "" = all of them.
anim_range :: proc(n: ^Node, name: string) -> (from, to: int, ok: bool) {
	last := frame_count(n) - 1
	if name == "" { return 0, last, true }
	list := n.animations
	for entry in strings.split_iterator(&list, ",") {
		if e, a, b, good := anim_entry(entry); good && e == name { return min(a, last), min(b, last), true }
	}
	return
}

anim_names :: proc(n: ^Node) -> string {
	names := make([dynamic]string, context.temp_allocator)
	list := n.animations
	for entry in strings.split_iterator(&list, ",") { if name, _, _, good := anim_entry(entry); good { append(&names, name) } }
	return len(names) == 0 ? "none" : strings.join(names[:], ", ", context.temp_allocator)
}

// Starts (or restarts) an animation. "" plays the whole sheet. False = there is none called like that.
anim_play :: proc(n: ^Node, name: string, restart := true) -> bool {
	from, to, ok := anim_range(n, name)
	if !ok { return false }
	if !restart && n.playing && n.animation == name { return true }
	set_text(&n.animation, name)
	n.anim_start, n.anim_end = from, to
	n.anim_time, n.frame, n.playing = 0, from, true
	return true
}

// `animation = "run"`. One that is not in the list is kept too, still, until the list has it.
anim_set :: proc(n: ^Node, v: ks.Value) -> string {
	name := v.(string)
	if anim_play(n, name) { return "" }
	warn("%s has no animation \"%s\" (it has: %s)", n.name, name, anim_names(n))
	set_text(&n.animation, name)
	n.anim_start, n.anim_end, n.playing = 0, -1, true
	return ""
}

anim_set_list :: proc(n: ^Node, v: ks.Value) -> string {
	set_text(&n.animations, v.(string))
	if !g.edit_mode { // there, it is being written
		list := n.animations
		for entry in strings.split_iterator(&list, ",") {
			e := strings.trim_space(entry)
			if _, _, _, good := anim_entry(e); !good && e != "" { warn("%s: \"%s\" is not an animation; they are like idle:0-3, run:4-9, jump:10", n.name, e) }
		}
	}
	anim_refresh(n)
	return ""
}

// The sheet or the list has changed: the frames of the current animation may be others.
anim_refresh :: proc(n: ^Node) {
	from, to, ok := anim_range(n, n.animation)
	n.anim_start, n.anim_end = from, ok ? to : -1
	n.frame = clamp(n.frame, 0, frame_count(n) - 1)
}

update_animations :: proc(dt: f64) {
	r := round_of(.Animated)
	for n in round_next(&r) { if goes_on(n) { anim_step(n, f32(dt)) } }
}

@(private = "file")
anim_step :: proc(n: ^Node, dt: f32) {
	if n.pose != nil {
		if mesh_animation_step(n, dt) { ks.emit_signal(&g.interp, n.sig_finished) }
		return
	}
	if n.kind != .AnimatedSprite2D || !n.playing { return }
	count := n.anim_end - n.anim_start + 1
	if count < 1 || n.fps <= 0 { return }
	n.anim_time += dt
	at := int(n.anim_time * n.fps)
	if at < count { n.frame = n.anim_start + at; return }
	if n.loop_anim {
		n.anim_time = math.mod(n.anim_time, f32(count) / n.fps)
		n.frame = n.anim_start + min(int(n.anim_time * n.fps), count - 1)
		return
	}
	n.frame, n.anim_time, n.playing = n.anim_end, 0, false
	ks.emit_signal(&g.interp, n.sig_finished)
}
