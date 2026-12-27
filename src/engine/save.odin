package engine

import "core:math"
import "core:os"
import "core:strconv"
import "core:strings"
import SDL "vendor:sdl2"
import ks "../kscript"

// Save (docs/SAVE.md): what a game remembers from one day to the next. Save.set("best", 12), Save.get("best", 0).
//
// One small text file per game in the folder that each system keeps for it. Values are kept as text from the moment they are
// set, so nothing a script changes later gets in by accident and the garbage collector has nothing to follow. The file is
// written by itself a moment after a change, when the game goes to the background and when it closes; always whole
// (write_file_whole), so that a power cut leaves the old one.

SAVE_HEADER :: "nuvia-save 1"
SAVE_FILE :: "game.save"
SAVE_WAIT :: 0.5 // seconds between writes
SAVE_DEPTH :: 32 // lists inside lists

Save_State :: struct {
	path:   string,
	items:  map[string]string, // key -> value, as in the file
	order:  [dynamic]string,   // keys, in the order they came
	loaded: bool,
	dirty:  bool,
	wait:   f64,
}
@(private) save: Save_State

// Where this game keeps its file. NUVIA_SAVE_DIR changes the folder (tests).
@(private = "file")
save_default_path :: proc() -> string {
	if dir := os.get_env("NUVIA_SAVE_DIR", context.temp_allocator); dir != "" { return strings.concatenate({dir, "/", SAVE_FILE}) }
	name := make([dynamic]u8, context.temp_allocator)
	for c in transmute([]u8)g.project.name { append(&name, c < 32 || strings.index_byte(`<>:"/\|?*`, c) >= 0 ? '_' : c) }
	for len(name) > 0 && (name[len(name) - 1] == '.' || name[len(name) - 1] == ' ') { pop(&name) }
	if len(name) == 0 { append(&name, "game") }
	dir := SDL.GetPrefPath("Nuvia", strings.clone_to_cstring(string(name[:]), context.temp_allocator))
	if dir == nil { return "" }
	defer SDL.free(rawptr(dir))
	return strings.concatenate({string(dir), SAVE_FILE})
}

@(private)
save_forget :: proc() {
	for k, v in save.items { delete(k); delete(v) }
	delete(save.items); delete(save.order); delete(save.path)
	save = {}
}

// Reads the file; "" = the one of this game. Lines that make no sense are left out and the file is kept aside.
save_open :: proc(path := "") {
	save_forget()
	save.loaded = true
	save.path = path != "" ? strings.clone(path) : save_default_path()
	if save.path == "" { warn("Save: this system gives no folder to save in"); return }
	data, ok := read_file(save.path, context.temp_allocator)
	if !ok { return }
	text := string(data)
	bad := 0
	first := true
	for line in strings.split_lines_iterator(&text) {
		l := strings.trim_space(line)
		if first { first = false; if l == SAVE_HEADER { continue }; bad += 1 }
		if l == "" { continue }
		p := Save_Reader{s = l}
		key, is_key := save_read_string(&p)
		save_skip(&p)
		if !is_key || p.i >= len(l) || l[p.i] != '=' { bad += 1; continue }
		value := strings.trim_space(l[p.i + 1:])
		check := Save_Reader{s = value, dry = true}
		_, good := save_read(&check, 0)
		save_skip(&check)
		if !good || check.i != len(value) { bad += 1; continue }
		save_put(key, strings.clone(value))
	}
	save.dirty = false
	if bad > 0 {
		aside := strings.concatenate({save.path, ".bad"}, context.temp_allocator)
		write_file(aside, data)
		warn("Save: %d %s of %s could not be read; the file is kept as %s.bad", bad, bad == 1 ? "line" : "lines", SAVE_FILE, SAVE_FILE)
	}
}

@(private = "file")
save_ready :: proc() { if !save.loaded { save_open() } }

// `value` is kept.
@(private = "file")
save_put :: proc(key, value: string) {
	if old, had := save.items[key]; had {
		if old == value { delete(value); return }
		delete(old)
		save.items[key] = value
	} else {
		k := strings.clone(key)
		save.items[k] = value
		append(&save.order, k)
	}
	save.dirty = true
}

save_write :: proc() -> bool {
	if !save.loaded || !save.dirty { return true }
	save.wait = SAVE_WAIT
	if save.path == "" { return false }
	sb := strings.builder_make(context.temp_allocator)
	strings.write_string(&sb, SAVE_HEADER + "\n")
	for k in save.order { ks.write_quoted(&sb, k); strings.write_string(&sb, " = "); strings.write_string(&sb, save.items[k]); strings.write_byte(&sb, '\n') }
	if !write_file_whole(save.path, sb.buf[:]) {
		warn("Save: cannot write %s", SAVE_FILE)
		save.wait = 10 // the disk may be full: do not insist every frame
		return false
	}
	save.dirty = false
	return true
}

@(private)
save_update :: proc(dt: f64) {
	save.wait -= dt
	if save.dirty && save.wait <= 0 { save_write() }
}

// ---------------- reading the values ----------------
//
// They are written by ks.write_literal().

// Reads only plain values: a save file cannot run anything, wherever it comes from.
@(private = "file")
Save_Reader :: struct { s: string, i: int, dry: bool } // dry: only checks, makes nothing

@(private = "file")
save_skip :: proc(p: ^Save_Reader) { for p.i < len(p.s) && (p.s[p.i] == ' ' || p.s[p.i] == '\t') { p.i += 1 } }

@(private = "file")
save_eat :: proc(p: ^Save_Reader, word: string) -> bool {
	save_skip(p)
	if !strings.has_prefix(p.s[p.i:], word) { return false }
	p.i += len(word)
	return true
}

// In the temp allocator.
@(private = "file")
save_read_string :: proc(p: ^Save_Reader) -> (string, bool) {
	if !save_eat(p, `"`) { return "", false }
	out := make([dynamic]u8, context.temp_allocator)
	for p.i < len(p.s) {
		c := p.s[p.i]
		p.i += 1
		if c == '"' { return string(out[:]), true }
		if c == '\\' {
			if p.i >= len(p.s) { break }
			c = p.s[p.i]
			p.i += 1
			switch c {
			case 'n': c = '\n'
			case 'r': c = '\r'
			case 't': c = '\t'
			case '0': c = 0
			}
		}
		append(&out, c)
	}
	return "", false
}

@(private = "file")
save_read_number :: proc(p: ^Save_Reader) -> (v: ks.Value, ok: bool) {
	save_skip(p)
	from := p.i
	whole := true
	loop: for p.i < len(p.s) {
		switch p.s[p.i] {
		case '0' ..= '9', '-', '+':
		case '.', 'e', 'E': whole = false
		case: break loop
		}
		p.i += 1
	}
	if from == p.i { return }
	if whole { n, good := strconv.parse_i64_of_base(p.s[from:p.i], 10); return n, good }
	f, good := strconv.parse_f64(p.s[from:p.i])
	return f, good && !math.is_inf(f)
}

@(private = "file")
save_read :: proc(p: ^Save_Reader, depth: int) -> (v: ks.Value, ok: bool) {
	if depth > SAVE_DEPTH + 1 { return }
	save_skip(p)
	if p.i >= len(p.s) { return }
	switch p.s[p.i] {
	case '"':
		s := save_read_string(p) or_return
		if p.dry { return nil, true }
		return ks.gc_string(strings.clone(s)), true
	case '[':
		p.i += 1
		a := p.dry ? nil : ks.new_array()
		if save_eat(p, "]") { return a, true }
		for {
			e := save_read(p, depth + 1) or_return
			if a != nil { append(&a.items, e) }
			if save_eat(p, "]") { return a, true }
			if !save_eat(p, ",") { return nil, false }
		}
	case '{':
		p.i += 1
		d := p.dry ? nil : ks.new_dict()
		if save_eat(p, "}") { return d, true }
		for {
			k := save_read_string(p) or_return
			if !save_eat(p, ":") { return nil, false }
			e := save_read(p, depth + 1) or_return
			if d != nil { ks.dict_set(d, k, e) }
			if save_eat(p, "}") { return d, true }
			if !save_eat(p, ",") { return nil, false }
		}
	case 'V':
		size := save_eat(p, "Vec2(") ? 2 : (save_eat(p, "Vec3(") ? 3 : 0)
		if size == 0 { return }
		c: [3]f32
		for i in 0 ..< size {
			if i > 0 && !save_eat(p, ",") { return nil, false }
			n := save_read_number(p) or_return
			f, _ := ks.to_f64(n)
			c[i] = f32(f)
		}
		if !save_eat(p, ")") { return nil, false }
		if size == 2 { return ks.Vec2{c.x, c.y}, true }
		return ks.Vec3(c), true
	case:
		if save_eat(p, "true") { return true, true }
		if save_eat(p, "false") { return false, true }
		if save_eat(p, "null") { return nil, true }
		return save_read_number(p)
	}
	return
}

// ---------------- KScript ----------------

save_object: Object

save_props := [?]ks.Host_Prop{
	{name = "path", get = proc(self: ^ks.Native) -> ks.Value { save_ready(); return text_value(save.path) }},
}

save_methods := [?]ks.Host_Method{
	{use = "set(key: String, value)", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value {
		save_ready()
		sb := strings.builder_make(context.temp_allocator)
		if what := ks.write_literal(&sb, a[1]); what != "" {
			ks.rt_error(it, 0, "Save.set(\"%s\"): %s cannot be saved; use numbers, texts, vectors, lists and dictionaries", a[0].(string), what)
			return nil
		}
		save_put(a[0].(string), strings.clone(strings.to_string(sb)))
		return nil
	}},
	{use = "get(key: String, default = null)", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value {
		save_ready()
		text, has := save.items[a[0].(string)]
		if !has { return a[1] }
		p := Save_Reader{s = text}
		v, _ := save_read(&p, 0)
		return v
	}},
	{use = "has(key: String) -> bool", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value { save_ready(); return a[0].(string) in save.items }},
	{use = "erase(key: String) -> bool", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value { // it tells whether it was there
		save_ready()
		if !(a[0].(string) in save.items) { return false }
		k, v := delete_key(&save.items, a[0].(string))
		for o, i in save.order { if o == k { ordered_remove(&save.order, i); break } }
		delete(k); delete(v)
		save.dirty = true
		return true
	}},
	{use = "clear()", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value {
		save_ready()
		save.dirty ||= len(save.order) > 0
		for k, v in save.items { delete(k); delete(v) }
		clear(&save.items); clear(&save.order)
		return nil
	}},
	{use = "keys() -> Array", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value { save_ready(); return texts_value(save.order[:]) }},
	{use = "write() -> bool", run = proc(it: ^ks.Interp, self: ^ks.Native, a: []ks.Value) -> ks.Value { save_ready(); return save_write() }}, // now, without waiting: before something risky
}
