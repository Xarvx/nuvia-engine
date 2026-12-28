package editor

import "core:mem/virtual"
import "core:slice"
import "core:strings"
import SDL "vendor:sdl2"
import mu "vendor:microui"
import "../engine"
import ks "../kscript"
import "../uni"

// What can be written in this place of a script: the names that are seen from there, what the thing before a dot has, the files,
// actions and nodes that a text names. And how the call that is being written is used.

Item :: struct {
	name:  string,
	about: string, // what it is, in dim letters: "float", "(speed: float) -> bool"
	put:   string, // what is written, when it is not its name
	icon:  mu.Icon,
	tint:  [4]u8,
	call:  bool,   // it goes with its parentheses,
	takes: bool,   // and the cursor inside of them
	group: int,    // the lower ones go first
}

Complete :: struct {
	open:  bool,
	items: [dynamic]Item, // the best first
	texts: virtual.Arena, // of the items
	sel:   int,
	top:   int,           // the first one that is seen
	start: int,           // where what is being written begins, in the line of the cursor
	whole: bool,          // inside of a text: what comes after the cursor changes too
}

@(private = "file")
Offer :: struct { items: [dynamic]Item, seen: map[string]bool }

@(private = "file")
offer :: proc(o: ^Offer, it: Item) {
	if it.name == "" || o.seen[it.name] { return }
	o.seen[it.name] = true
	append(&o.items, it)
}

@(private = "file")
offer_names :: proc(o: ^Offer, names: ..string, icon := IC_CODE, tint := C_TEXT_DIM, group := 0) { for name in names { offer(o, {name = name, icon = icon, tint = tint, group = group}) } }

complete_close :: proc() { ed.ac.open = false }

// Looks at what is written before the cursor. asked = it was asked for, with Ctrl+Space.
complete_update :: proc(d: ^Doc, asked := false) {
	line := string(d.lines[d.cy][:])
	before := line[:d.cx]
	pieces := pieces_of(before)
	last: Piece
	if len(pieces) > 0 { last = pieces[len(pieces) - 1] }
	touching := last.to == len(before) && last.to > 0 // the cursor is at its end
	o := Offer{make([dynamic]Item, context.temp_allocator), make(map[string]bool, context.temp_allocator)}
	s := scope_of(d, d.cy)
	from, least, whole := d.cx, 0, false
	complete_close()
	if has_sel(d) { return }
	#partial switch last.kind {
	case .Comment: return
	case .Text:
		if text_ended(before[last.from:]) { return }
		from, whole = last.from + 1, true
		offer_texts(&o, s, before, pieces)
	case .Path:
		if !touching { return }
		from = last.from + 1
		if from < len(before) && before[from] == '"' { from, whole = from + 1, true }
		offer_paths(&o, s.node, !whole)
	case .Note:
		if !touching { return }
		from = last.from + 1
		offer_names(&o, "export", "ready", icon = IC_BOOKMARK)
	case:
		if last.kind == .Number && touching { return }
		if last.kind == .Name && touching { from = last.from; pieces = pieces[:len(pieces) - 1] }
		least = offer_here(&o, s, before, pieces)
	}
	typed := before[from:]
	if !asked && len(typed) < least { return }

	exact := false
	fits := make([dynamic]Item, context.temp_allocator)
	for it in o.items {
		it := it
		at := 2
		switch {
		case typed == "":                         at = 0
		case strings.has_prefix(it.name, typed):  at = 0
		case uni.starts(it.name, typed):          at = 1
		case !uni.has(it.name, typed):            continue
		}
		exact ||= it.name == typed && !it.call
		it.group += at * 100
		append(&fits, it)
	}
	if len(fits) == 0 || (len(fits) == 1 && fits[0].name == typed && fits[0].put == "" && !fits[0].call) { return }
	slice.sort_by(fits[:], proc(a, b: Item) -> bool { return a.group < b.group || (a.group == b.group && path_less(a.name, b.name)) })
	ac := &ed.ac
	virtual.arena_free_all(&ac.texts)
	keep := virtual.arena_allocator(&ac.texts)
	clear(&ac.items)
	for it in fits {
		copy := it
		copy.name, copy.about, copy.put = strings.clone(it.name, keep), strings.clone(it.about, keep), strings.clone(it.put, keep)
		append(&ac.items, copy)
	}
	ac.open, ac.sel, ac.top, ac.start, ac.whole = true, 0, 0, from, whole
	if exact { ac.sel = -1 } // it is already all written: Enter goes to the next line
}

@(private = "file")
text_ended :: proc(text: string) -> bool { return len(text) > 1 && text_end(text, 0) == len(text) && text[len(text) - 1] == text[0] && !strings.has_suffix(text, "\\\"") }

// What goes in the place where a name begins, after those pieces. It gives how many letters have to be written before it is shown.
@(private = "file")
offer_here :: proc(o: ^Offer, s: Scope, line: string, pieces: []Piece) -> (least: int) {
	n := len(pieces)
	last: Piece
	if n > 0 { last = pieces[n - 1] }
	word := line[last.from:last.to]
	if last.to > 0 && is_sign(line, last, '.') { offer_members(o, s, known_before(s, line[:last.from])); return }
	first := 0
	for first < n && pieces[first].kind == .Note { first += 1 }
	start := first < n ? line[pieces[first].from:pieces[first].to] : ""
	if last.kind == .Name {
		switch word {
		case "func": offer_events(o, s); return
		case "var", "const", "signal", "for": return // a new name
		case "extends": offer_kinds(o); return
		}
	}
	switch start { // var speed: |   func hit(by: |   func hit() -> |
	case "var", "const", "func", "signal":
		depth, given := 0, false // in the parentheses, and with a value
		for p in pieces {
			switch {
			case p.kind != .Sign: continue
			case line[p.from] == '(': depth += 1
			case line[p.from] == ')': depth -= 1
			case line[p.from] == ',': given = depth > 1 && given
			case line[p.from] == '=': given = true
			}
		}
		args := start == "func" || start == "signal"
		if (word == ":" && !given && args == (depth > 0)) || (word == ">" && start == "func") { offer_types(o); return }
		if !given { return }
	case "extends": return
	}
	offer_scope(o, s, n == 0)
	return 2
}

// The names that a line sees. start = it goes at the beginning of the line.
@(private = "file")
offer_scope :: proc(o: ^Offer, s: Scope, start: bool) {
	if start && indent_of(s.doc.lines[s.y][:]) == 0 { offer_names(o, "extends", "var", "const", "signal", "func", tint = {198, 120, 221, 255}); return }
	for d in locals_at(s.doc, s.y) { offer_decl(o, s, d, 0) }
	for d in script_decls(s.path) { if !d.inside { offer_decl(o, s, d, 1) } }
	offer_kind(o, s.kind, 2)
	for k in ks.Token_Kind.KW_Extends ..= ks.Token_Kind.KW_Match { offer(o, {name = ks.TOKEN_SIGN[k], icon = IC_CODE, tint = {198, 120, 221, 255}, group = 3}) }
	for a in engine.g.project.autoloads { offer(o, {name = a.name, about = a.path, icon = IC_GLOBE, tint = {86, 182, 194, 255}, group = 3}) }
	for name, global in engine.g.interp.globals {
		it := Item{name = name, icon = IC_CODE, tint = {97, 175, 239, 255}, group = 3}
		if _, is_object := global.value.(^ks.Native); is_object {
			it.icon, it.tint = IC_GLOBE, {86, 182, 194, 255}
			if kind, is_kind := engine.node_kind_from_name(name); is_kind { it.icon, it.tint = kind_icon(kind) }
		} else if e, ok := doc_lookup(name, ""); ok { sig_item(&it, e.sig) }
		offer(o, it)
	}
}

// "jump(speed: float) -> bool": it goes with its parentheses, and what it takes is said beside.
@(private = "file")
sig_item :: proc(it: ^Item, sig: string) {
	open := strings.index_byte(sig, '(')
	if open < 0 || !strings.has_suffix(sig[:open], it.name) { return }
	inside := sig[open + 1:]
	close := strings.index_byte(inside, ')')
	it.call, it.takes, it.about = true, close != 0, sig[open:]
}

@(private = "file")
offer_decl :: proc(o: ^Offer, s: Scope, d: Decl, group: int) {
	it := Item{name = d.name, group = group}
	it.icon, it.tint = decl_icon(d.kind)
	#partial switch d.kind {
	case .Func:   sig_item(&it, d.text)
	case .Signal: it.about = d.args != "" ? strings.concatenate({"(", d.args, ")"}, context.temp_allocator) : ""
	case:
		it.about = d.type
		if d.type == "" && len(o.items) < 200 { it.about = known_name(known_decl(s, d, 0)) }
	}
	offer(o, it)
}

@(private = "file")
offer_kind :: proc(o: ^Offer, kind: engine.Node_Kind, group: int, any := false) {
	for &p in engine.PROPS {
		if kind not_in p.kinds && !any { continue }
		about := known_name(known_prop(kind, p.name) or_else Known{})
		offer(o, {name = p.name, about = about, icon = p.type == .Signal ? IC_SIGNAL : IC_SLIDERS, tint = p.type == .Signal ? {229, 192, 123, 255} : {86, 182, 194, 255}, group = group})
	}
	for &m in engine.node_methods() {
		if kind not_in m.kinds && !any { continue }
		it := Item{name = m.host.name, icon = IC_CODE, tint = {97, 175, 239, 255}, group = group}
		sig_item(&it, m.use)
		offer(o, it)
	}
}

// What can go after the dot of something.
@(private = "file")
offer_members :: proc(o: ^Offer, s: Scope, k: Known) {
	names := make([dynamic]string, context.temp_allocator)
	switch {
	case k.is_node:
		if k.script != "" { for d in script_decls(k.script) { if !d.inside { offer_decl(o, scope_in(k), d, 0) } } }
		offer_kind(o, k.kind, 1, k.kind == .Node && !k.sure)
		return
	case k.vt != nil:
		k.vt.names(&ks.Native{vt = k.vt}, &names)
		for name in names {
			it := Item{name = name, icon = IC_SLIDERS, tint = {86, 182, 194, 255}}
			if use := k.vt.use(&ks.Native{vt = k.vt}, name); use != "" { it.icon, it.tint = IC_CODE, {97, 175, 239, 255}; sig_item(&it, use) } else {
				it.about = known_name(known_member(k, name, false, "", 0))
			}
			offer(o, it)
		}
		return
	case k.type != .Any: ks.method_names(k.type, &names)
	case: // it can be anything: a node, or a value
		offer_kind(o, .Node, 1, true)
		for t in ks.Type { ks.method_names(t, &names) }
	}
	if k.type == .Vec2 || k.type == .Vec3 {
		offer(o, {name = "x", about = "float", icon = IC_SLIDERS, tint = {86, 182, 194, 255}})
		offer(o, {name = "y", about = "float", icon = IC_SLIDERS, tint = {86, 182, 194, 255}})
		if k.type == .Vec3 { offer(o, {name = "z", about = "float", icon = IC_SLIDERS, tint = {86, 182, 194, 255}}) }
	}
	for name in names {
		it := Item{name = name, icon = IC_CODE, tint = {97, 175, 239, 255}, group = 1}
		e, told := doc_lookup(name, "")
		if !told { continue } // it is another name for one of the others: push_back
		sig_item(&it, e.sig)
		it.call = true
		offer(o, it)
	}
}

// The functions that the engine calls by itself.
@(private = "file")
offer_events :: proc(o: ^Offer, s: Scope) {
	for e in doc_all() {
		if !strings.has_prefix(e.sig, "func _") { continue }
		taken := false
		for d in script_decls(s.path) { taken ||= d.kind == .Func && d.name == e.name }
		if !taken { offer(o, {name = e.name, about = strings.trim_suffix(e.sig[5 + len(e.name):], ":"), put = e.sig[5:], icon = IC_CODE, tint = {229, 192, 123, 255}}) }
	}
}

@(private = "file")
offer_kinds :: proc(o: ^Offer) { for name, kind in engine.NODE_KIND_NAMES { icon, tint := kind_icon(kind); offer(o, {name = name, icon = icon, tint = tint, group = 1}) } }

@(private = "file")
offer_types :: proc(o: ^Offer) {
	offer_names(o, "int", "float", "bool", "String", "Vec2", "Vec3", "Array", "Dict", "Callable", "Signal", icon = IC_CODE, tint = {86, 182, 194, 255})
	offer_kinds(o)
}

// The paths of the nodes under one. plain = only those that can be written without quotes.
@(private = "file")
offer_paths :: proc(o: ^Offer, n: ^Node, plain: bool, base := "") {
	if n == nil || len(o.items) > 2000 { return }
	for c in n.children {
		path := base == "" ? c.name : strings.concatenate({base, "/", c.name}, context.temp_allocator)
		icon, tint := kind_icon(c.kind)
		it := Item{name = path, about = engine.NODE_KIND_NAMES[c.kind], icon = icon, tint = tint, group = strings.count(path, "/")}
		if plain && !path_is_plain(path) { it.put = strings.concatenate({"\"", path, "\""}, context.temp_allocator) }
		offer(o, it)
		offer_paths(o, c, plain, path)
	}
}

// What the text that is being written may be, by the call that it is for.
@(private = "file")
offer_texts :: proc(o: ^Offer, s: Scope, line: string, pieces: []Piece) {
	at, depth, arg := len(pieces) - 2, 0, 0
	look: for ; at >= 0; at -= 1 {
		if pieces[at].kind != .Sign { continue }
		switch line[pieces[at].from] {
		case ')', ']', '}': depth += 1
		case ',': if depth == 0 { arg += 1 }
		case '(', '[', '{': if depth == 0 { break look }; depth -= 1
		}
	}
	name, target: string
	object: Known // whose it is
	if at > 0 && line[pieces[at].from] == '(' && pieces[at - 1].kind == .Name { // name(...
		p := pieces[at - 1]
		name = line[p.from:p.to]
		if at > 1 && is_sign(line, pieces[at - 2], '.') { object = known_before(s, line[:pieces[at - 2].from]) }
	} else if at < 0 && len(pieces) > 2 { // something = "...
		object.kind = s.kind
		for p, i in pieces {
			if !is_sign(line, p, '=') || i == 0 || pieces[i - 1].kind != .Name { continue }
			target = line[pieces[i - 1].from:pieces[i - 1].to]
			if i > 1 && is_sign(line, pieces[i - 2], '.') { object = known_before(s, line[:pieces[i - 2].from]) }
			break
		}
	}
	files :: proc(o: ^Offer, sorts: ..File_Sort) {
		for f in ed.files { sort := file_sort(f); for x in sorts { if x == sort { icon, tint := file_icon(f); offer(o, {name = f, icon = icon, tint = tint}) } } }
	}
	of_models :: proc(o: ^Offer, n: ^Node, morphs: bool) {
		if n == nil { return }
		if n.model != nil && n.model.rig != nil {
			if morphs { for m in n.model.rig.morphs { offer(o, {name = m.name, about = n.name, icon = IC_SLIDERS, tint = C_TEXT_DIM}) } } else { for c in n.model.rig.clips { offer(o, {name = c.name, about = n.name, icon = IC_ANIMATED_SPRITE, tint = C_TEXT_DIM}) } }
		}
		for c in n.children { of_models(o, c, morphs) }
	}
	switch {
	case strings.contains(name, "action") || name == "get_axis" || name == "get_vector":
		for a in engine.g.project.inputs { offer(o, {name = a.name, icon = IC_KEYBOARD, tint = {240, 200, 110, 255}}) }
		offer_names(o, ..engine.action_names(), icon = IC_KEYBOARD, group = 1)
	case name == "change_scene" || name == "instantiate": files(o, .Scene)
	case object.name == "Audio": files(o, .Sound)
	case name == "get_node": offer_paths(o, object.is_node ? object.node : s.node, false)
	case name == "set_morph" || name == "get_morph": of_models(o, object.node != nil ? object.node : scene_root(), true)
	case name == "play" || name == "play_once": of_models(o, object.node != nil ? object.node : scene_root(), false)
	case (name == "tween" || name == "go") && arg == 1: // the property of a node
		of := known_before(s, line[pieces[at].to:pieces[len(pieces) - 2].from])
		for &p in engine.PROPS {
			if p.type == .Signal || .Read in p.flags || (of.is_node && of.kind not_in p.kinds && (of.kind != .Node || of.sure)) { continue }
			offer(o, {name = p.name, about = known_name(known_prop(of.kind, p.name) or_else {}), icon = IC_SLIDERS, tint = {86, 182, 194, 255}})
		}
	case name == "ease" || (name == "tween" && arg == 4): offer_names(o, ..engine.ease_names(), icon = IC_SLIDERS)
	case name == "tr" || name == "tr_n": for key in engine.i18n.merged { offer(o, {name = key, icon = IC_GLOBE, tint = C_TEXT_DIM}) }
	case target == "script": files(o, .Script)
	case target == "texture" || target == "texture_down" || target == "texture_stick": files(o, .Picture)
	case target == "model": files(o, .Model)
	case target == "font": files(o, .Font)
	case target != "": // a property that is one of a few names
		if p := engine.find_prop(object.kind, target); p != nil && p.names != nil { for x in p.names() { offer(o, {name = x, icon = IC_SLIDERS, tint = C_TEXT_DIM}) } }
	}
}

// ---------------- choosing one ----------------

// true = it was for the list.
complete_key :: proc(d: ^Doc, sym: SDL.Keycode) -> bool {
	ac := &ed.ac
	if !ac.open { return false }
	n := len(ac.items)
	#partial switch sym {
	case .UP:       ac.sel = ac.sel <= 0 ? n - 1 : ac.sel - 1
	case .DOWN:     ac.sel = (ac.sel + 1) % n
	case .PAGEUP:   ac.sel = max(ac.sel - ROWS, 0)
	case .PAGEDOWN: ac.sel = min(ac.sel + ROWS, n - 1)
	case .TAB:      ac.sel = max(ac.sel, 0); complete_accept(d)
	case .RETURN, .KP_ENTER:
		if ac.sel < 0 { complete_close(); return false }
		complete_accept(d)
	case .ESCAPE: complete_close()
	case .LEFT, .RIGHT, .HOME, .END: complete_close(); return false
	case: return false
	}
	if ac.sel >= 0 { ac.top = clamp(ac.top, ac.sel - ROWS + 1, ac.sel) }
	return true
}

complete_accept :: proc(d: ^Doc) {
	ac := &ed.ac
	if !ac.open || ac.sel < 0 || ac.sel >= len(ac.items) { return }
	it := ac.items[ac.sel]
	complete_close()
	edit_start(d)
	typed := strings.clone(string(d.lines[d.cy][ac.start:d.cx]), context.temp_allocator)
	d.hint_on = it.call && it.takes
	Put :: struct { it: Item, typed: string, whole: bool }
	each_cursor(d, proc(d: ^Doc, data: rawptr) {
		p := (^Put)(data)
		line := string(d.lines[d.cy][:])
		if !strings.has_suffix(line[:d.cx], p.typed) { return } // another cursor, where something else is written
		a, b := Spot{d.cy, d.cx - len(p.typed)}, cursor(d)
		if p.whole && a.x > 0 { // the rest of the text goes too
			end := text_end(line, a.x - 1)
			if end > b.x { b.x = line[end - 1] == line[a.x - 1] ? end - 1 : end }
		}
		text, back := p.it.put != "" ? p.it.put : p.it.name, 0
		if p.it.call && !strings.has_prefix(line[b.x:], "(") {
			text = strings.concatenate({text, "()"}, context.temp_allocator)
			if p.it.takes { back = 1 }
		}
		end := change(d, a, b, text)
		end.x -= back
		cursor_to(d, end)
	}, &Put{it, typed, ac.whole})
}

// ---------------- how it looks ----------------

@(private = "file") ROWS :: 10

@(private = "file")
row_high :: proc() -> i32 { return max(tall(24), i32(line_h)) }

@(private = "file")
complete_rect :: proc(d: ^Doc, ta: mu.Rect) -> mu.Rect {
	sans := &ed.ui.fonts[.Small]
	w: i32 = 220
	for it in ed.ac.items[ed.ac.top:min(ed.ac.top + ROWS, len(ed.ac.items))] { w = max(w, i32(columns(it.name) * cell_w) + 50 + (it.about != "" ? min(text_width(&ed.ui, sans, it.about), 260) + 16 : 0)) }
	w = min(w, max(ta.w - 20, 160))
	h := i32(min(len(ed.ac.items), ROWS)) * row_high() + 8
	x := ta.x + i32((visual_col(d.lines[d.cy][:], ed.ac.start) - d.left) * cell_w) - 30
	y := ta.y + i32((d.cy - d.top + 1) * line_h)
	if y + h > ta.y + ta.h && y - i32(line_h) - h >= ta.y { y -= i32(line_h) + h }
	return {clamp(x, ta.x, max(ta.x + ta.w - w - 14, ta.x)), y, w, h}
}

draw_complete :: proc(d: ^Doc, ta: mu.Rect) {
	ac := &ed.ac
	if !ac.open || d.cy < d.top { return }
	ui, rend := &ed.ui, ed.ui.renderer
	r := complete_rect(d, ta)
	fill_round(rend, r.x - 1, r.y - 1, r.w + 2, r.h + 2, 6, C_BORDER)
	fill_round(rend, r.x, r.y, r.w, r.h, 5, C_BG_RAISED)
	SDL.RenderSetClipRect(rend, &SDL.Rect{r.x, r.y, r.w, r.h})
	high := row_high()
	for i in 0 ..< min(ROWS, len(ac.items) - ac.top) {
		it := ac.items[ac.top + i]
		y := r.y + 4 + i32(i) * high
		if ac.top + i == ac.sel { fill_round(rend, r.x + 3, y, r.w - 6, high, 4, C_ACCENT_BG) }
		draw_icon(rend, it.icon, {r.x + 8, y + (high - 16) / 2, 16, 16}, it.tint)
		draw_mono(ui, r.x + 30, y + (high - i32(line_h)) / 2, it.name, C_TEXT)
		if it.about != "" {
			from := r.x + 30 + i32(columns(it.name) * cell_w) + 14
			about := fit_text(mu.Font(&ui.fonts[.Small]), it.about, r.x + r.w - 14 - from)
			draw_text(ui, .Small, r.x + r.w - 12 - text_width(ui, &ui.fonts[.Small], about), y + (high - ui.fonts[.Small].height) / 2, about, C_TEXT_DIM)
		}
	}
	if len(ac.items) > ROWS { // where it is
		h := max((r.h - 8) * ROWS / i32(len(ac.items)), 12)
		y := r.y + 4 + (r.h - 8 - h) * i32(ac.top) / i32(len(ac.items) - ROWS)
		fill_round(rend, r.x + r.w - 6, y, 3, h, 1, {104, 112, 140, 255})
	}
	SDL.RenderSetClipRect(rend, nil)
}

// Is the mouse over the list? With a click there, it is chosen.
complete_mouse :: proc(d: ^Doc, ta: mu.Rect, mx, my: i32, click: bool) -> bool {
	if !ed.ac.open { return false }
	r := complete_rect(d, ta)
	if !point_in(r, mx, my) { return false }
	if click {
		i := ed.ac.top + int(my - r.y - 4) / int(row_high())
		if my >= r.y + 4 && i < len(ed.ac.items) { ed.ac.sel = i; complete_accept(d) }
	}
	return true
}

complete_wheel :: proc(d: ^Doc, ta: mu.Rect, mx, my: i32, notches: int) -> bool {
	if !ed.ac.open || !point_in(complete_rect(d, ta), mx, my) { return false }
	ed.ac.top = clamp(ed.ac.top - notches * 3, 0, max(len(ed.ac.items) - ROWS, 0))
	return true
}

// Over the line of the cursor: how the call that is being written is used, with the argument that comes now in bright letters.
draw_call_hint :: proc(d: ^Doc, ta: mu.Rect) {
	if !d.hint_on || ed.ac.open || !ed.code_focus || d.cy < d.top { return }
	use, arg, ok := call_at(d)
	if !ok { d.hint_on = false; return }
	open := strings.index_byte(use, '(')
	close := open < 0 ? -1 : open + strings.index_byte(use[open:], ')')
	if close <= open + 1 { return }
	ui := &ed.ui
	w := i32(columns(use) * cell_w) + 20
	x := ta.x + i32((visual_col(d.lines[d.cy][:], d.cx) - d.left) * cell_w) - i32((open + 1) * cell_w) - 10
	y := ta.y + i32((d.cy - d.top) * line_h) - i32(line_h) - 6
	if y < ta.y { y += 2 * i32(line_h) + 8 }
	x = clamp(x, ta.x, max(ta.x + ta.w - w - 14, ta.x))
	fill_round(ui.renderer, x - 1, y - 1, w + 2, i32(line_h) + 4, 5, C_BORDER)
	fill_round(ui.renderer, x, y, w, i32(line_h) + 2, 4, C_BG_RAISED)
	at := x + 10
	put :: proc(ui: ^UI, at: ^i32, y: i32, s: string, c: [4]u8) { draw_mono(ui, at^, y, s, c); at^ += i32(columns(s) * cell_w) }
	put(ui, &at, y + 1, use[:open + 1], C_TEXT_DIM)
	inside, i := use[open + 1:close], 0
	for part in strings.split_iterator(&inside, ",") {
		if i > 0 { put(ui, &at, y + 1, ",", C_TEXT_DIM) }
		put(ui, &at, y + 1, part, i == arg ? {255, 255, 255, 255} : C_TEXT_DIM)
		i += 1
	}
	put(ui, &at, y + 1, use[close:], C_TEXT_DIM)
}
