package engine

// Konsole: the developer console of a running game (docs/KONSOLE.md).
//
// SECURITY MODEL. Whether the console exists is decided ONCE, at start, by konsole_decide() from two facts only:
// "is this game running from a pack?" and the `konsole` value in project.nuvia (which the exporter rewrites inside the pack).
// No key, command-line argument or environment variable can change that decision, and a packed release build never
// reads anything else. With the console Off every Konsole.* call is a silent no-op, so scripts behave the same.

import "core:crypto/sha2"
import "core:encoding/hex"
import "core:fmt"
import "core:strconv"
import "core:strings"
import "core:unicode/utf8"
import SDL "vendor:sdl2"
import ks "../kscript"

Konsole_Mode :: enum {
	Off,     // no console at all
	Debug,   // development runs and debug exports: every engine command, any registered command, key `
	Limited, // a release build whose developer asked for it (konsole = on): only the commands the game registers, own key combo, optional password
}

// `packed`: running from an exported pack. `setting`: project.nuvia `konsole` (the exporter writes off | on | debug into the pack).
konsole_decide :: proc(packed: bool, setting: string) -> Konsole_Mode {
	if packed {
		switch setting {
		case "debug": return .Debug
		case "on":    return .Limited
		}
		return .Off // anything else, including a missing or damaged value
	}
	return setting == "off" ? .Off : .Debug
}

Konsole_Command :: struct { name, help: string, fn: ^ks.Callable }

Konsole_State :: struct {
	mode:      Konsole_Mode,
	open:      bool,
	lines:     [dynamic]string,
	input:     [dynamic]u8,
	cursor:    int,
	history:   [dynamic]string,
	hist_pos:  int,
	scroll:    int,
	cmds:      [dynamic]Konsole_Command,
	skip_text: bool, // the key that opened the console also produces a TEXTINPUT: ignore it
	// Limited mode: own combo and optional password
	combo_mods: SDL.Keymod,
	combo_key:  SDL.Scancode,
	pass_hash:  string,
	unlocked:   bool,
	attempts:   int,
	locked_out: bool,
	retry_at:   f64,
}

kon: Konsole_State

KONSOLE_SALT :: "nuvia-konsole:"

// What goes into project.nuvia (`konsole_pass`): never the password itself.
konsole_hash :: proc(password: string) -> string {
	ctx: sha2.Context_256
	sha2.init_256(&ctx)
	sha2.update(&ctx, transmute([]byte)string(KONSOLE_SALT))
	sha2.update(&ctx, transmute([]byte)password)
	sum: [32]byte
	sha2.final(&ctx, sum[:])
	return string(hex.encode(sum[:], context.temp_allocator))
}

konsole_init :: proc() {
	kon = {}
	if g.edit_mode || g.headless { return }
	kon.mode = konsole_decide(vfs.pack != nil, g.project.konsole)
	if kon.mode == .Limited {
		kon.pass_hash = strings.to_lower(g.project.konsole_pass, context.temp_allocator)
		kon.pass_hash = strings.clone(kon.pass_hash)
		kon.unlocked = kon.pass_hash == ""
		kon.combo_mods, kon.combo_key = parse_combo(g.project.konsole_key == "" ? "ctrl+shift+f10" : g.project.konsole_key)
		if kon.combo_key == .UNKNOWN { kon.mode = .Off } // an unreadable combo means no way to open it: stay closed
	}
	debug_install()
	if kon.mode != .Off { konsole_log(fmt.tprintf("Konsole (%s). Type help.", kon.mode == .Debug ? "debug" : "limited")) }
}

parse_combo :: proc(s: string) -> (mods: SDL.Keymod, key: SDL.Scancode) {
	key = .UNKNOWN
	for part in strings.split(strings.to_lower(s, context.temp_allocator), "+", context.temp_allocator) {
		p := strings.trim_space(part)
		switch p {
		case "ctrl", "control": mods += {.LCTRL}
		case "shift": mods += {.LSHIFT}
		case "alt": mods += {.LALT}
		case "": 
		case: key = SDL.GetScancodeFromName(strings.clone_to_cstring(p, context.temp_allocator))
		}
	}
	return
}

// Appends a line to the console (engine messages only show in Debug; `always` is for the console's own answers).
konsole_log :: proc(msg: string, always := false) {
	if kon.mode == .Off || (kon.mode == .Limited && !always) { return }
	for line in strings.split_lines(msg, context.temp_allocator) { append(&kon.lines, strings.clone(line)) }
	for len(kon.lines) > 400 { delete(kon.lines[0]); ordered_remove(&kon.lines, 0) }
	kon.scroll = 0
}

konsole_say :: proc(format: string, args: ..any) { konsole_log(fmt.tprintf(format, ..args), true) }

konsole_trace :: proc() {
	for c in kon.cmds { ks.gc_mark_value(c.fn) }
}

konsole_set_open :: proc(on: bool) {
	if kon.mode == .Off || on == kon.open { return }
	if on && kon.locked_out { return }
	kon.open = on
	if on { SDL.StartTextInput() } else { SDL.StopTextInput() }
}

konsole_ask_password :: proc() -> bool { return kon.mode == .Limited && !kon.unlocked }

// Called for every SDL event before the game sees it. Returns true when the console used it.
konsole_event :: proc(e: ^SDL.Event) -> bool {
	if kon.mode == .Off { return false }
	#partial switch e.type {
	case .KEYDOWN:
		sc := e.key.keysym.scancode
		mod := e.key.keysym.mod
		toggle := false
		switch kon.mode {
		case .Debug:
			toggle = sc == .GRAVE || sc == .F12
		case .Limited:
			ctrl := .LCTRL in mod || .RCTRL in mod
			shift := .LSHIFT in mod || .RSHIFT in mod
			alt := .LALT in mod || .RALT in mod
			want_c, want_s, want_a := .LCTRL in kon.combo_mods, .LSHIFT in kon.combo_mods, .LALT in kon.combo_mods
			toggle = sc == kon.combo_key && ctrl == want_c && shift == want_s && alt == want_a
		case .Off:
		}
		if toggle { konsole_set_open(!kon.open); kon.skip_text = true; return true }
		if !kon.open { return false }
		konsole_key(e)
		return true
	case .TEXTINPUT:
		if !kon.open { return false }
		if kon.skip_text { kon.skip_text = false; return true }
		txt := string(cstring(&e.text.text[0]))
		if kon.cursor > len(kon.input) { kon.cursor = len(kon.input) }
		inject_at(&kon.input, kon.cursor, ..transmute([]u8)txt)
		kon.cursor += len(txt)
		return true
	case .MOUSEWHEEL:
		if !kon.open { return false }
		kon.scroll = max(kon.scroll + int(e.wheel.y), 0)
		return true
	case .MOUSEBUTTONDOWN, .MOUSEBUTTONUP, .MOUSEMOTION, .FINGERDOWN, .FINGERUP, .FINGERMOTION:
		return kon.open // the game does not see the pointer while the console is open
	}
	return false
}

prev_rune_start :: proc(b: []u8, i: int) -> int {
	j := i - 1
	for j > 0 && (b[j] & 0xC0) == 0x80 { j -= 1 }
	return max(j, 0)
}

konsole_key :: proc(e: ^SDL.Event) {
	sc := e.key.keysym.scancode
	ctrl := .LCTRL in e.key.keysym.mod || .RCTRL in e.key.keysym.mod
	#partial switch sc {
	case .ESCAPE: konsole_set_open(false)
	case .RETURN, .KP_ENTER: konsole_submit()
	case .BACKSPACE:
		if kon.cursor > 0 {
			s := prev_rune_start(kon.input[:], kon.cursor)
			remove_range(&kon.input, s, kon.cursor)
			kon.cursor = s
		}
	case .DELETE:
		if kon.cursor < len(kon.input) {
			_, n := utf8.decode_rune(kon.input[kon.cursor:])
			remove_range(&kon.input, kon.cursor, kon.cursor + n)
		}
	case .LEFT:  if kon.cursor > 0 { kon.cursor = prev_rune_start(kon.input[:], kon.cursor) }
	case .RIGHT: if kon.cursor < len(kon.input) { _, n := utf8.decode_rune(kon.input[kon.cursor:]); kon.cursor += n }
	case .HOME: kon.cursor = 0
	case .END:  kon.cursor = len(kon.input)
	case .UP:
		if len(kon.history) > 0 && !konsole_ask_password() {
			kon.hist_pos = max(kon.hist_pos - 1, 0)
			clear(&kon.input); append(&kon.input, ..transmute([]u8)kon.history[kon.hist_pos]); kon.cursor = len(kon.input)
		}
	case .DOWN:
		if kon.hist_pos < len(kon.history) - 1 {
			kon.hist_pos += 1
			clear(&kon.input); append(&kon.input, ..transmute([]u8)kon.history[kon.hist_pos]); kon.cursor = len(kon.input)
		} else { kon.hist_pos = len(kon.history); clear(&kon.input); kon.cursor = 0 }
	case .PAGEUP:   kon.scroll += 6
	case .PAGEDOWN: kon.scroll = max(kon.scroll - 6, 0)
	case .TAB: konsole_complete()
	case .L: if ctrl { clear(&kon.lines) }
	case .V:
		if ctrl {
			if clip := SDL.GetClipboardText(); clip != nil {
				txt, _ := strings.replace_all(string(clip), "\n", " ", context.temp_allocator)
				inject_at(&kon.input, kon.cursor, ..transmute([]u8)txt)
				kon.cursor += len(txt)
				SDL.free(rawptr(clip))
			}
		}
	}
}

konsole_complete :: proc() {
	if konsole_ask_password() { return }
	prefix := string(kon.input[:])
	if prefix == "" || strings.contains_rune(prefix, ' ') { return }
	found := ""
	n := 0
	for name in konsole_command_names() { if strings.has_prefix(name, prefix) { found = name; n += 1 } }
	if n == 1 { clear(&kon.input); append(&kon.input, ..transmute([]u8)found); append(&kon.input, ' '); kon.cursor = len(kon.input) }
	else if n > 1 {
		names := make([dynamic]string, context.temp_allocator)
		for name in konsole_command_names() { if strings.has_prefix(name, prefix) { append(&names, name) } }
		konsole_say("%s", strings.join(names[:], "  ", context.temp_allocator))
	}
}

BUILTIN_DEBUG :: [?]string{"help", "clear", "fps", "lang", "tree", "get", "set", "eval", "scene", "reload", "pause", "resume", "quit", "close"}
BUILTIN_LIMITED :: [?]string{"help", "clear", "close"}

konsole_command_names :: proc() -> []string {
	out := make([dynamic]string, context.temp_allocator)
	if kon.mode == .Debug { for n in BUILTIN_DEBUG { append(&out, n) } } else { for n in BUILTIN_LIMITED { append(&out, n) } }
	for c in kon.cmds { append(&out, c.name) }
	return out[:]
}

konsole_submit :: proc() {
	line := strings.clone(strings.trim_space(string(kon.input[:])), context.temp_allocator)
	clear(&kon.input)
	kon.cursor = 0
	if konsole_ask_password() {
		if g.time < kon.retry_at { return }
		if konsole_hash(line) == kon.pass_hash {
			kon.unlocked, kon.attempts = true, 0
			konsole_say("Unlocked.")
		} else {
			kon.attempts += 1
			kon.retry_at = g.time + 1.5
			if kon.attempts >= 3 { kon.locked_out = true; konsole_say("Too many attempts. Locked until the game restarts."); konsole_set_open(false) } else { konsole_say("Wrong password.") }
		}
		return
	}
	if line == "" { return }
	konsole_log(fmt.tprintf("> %s", line), true)
	append(&kon.history, strings.clone(line))
	kon.hist_pos = len(kon.history)
	konsole_exec(line)
}

split_args :: proc(line: string) -> []string {
	out := make([dynamic]string, context.temp_allocator)
	i := 0
	for i < len(line) {
		for i < len(line) && line[i] == ' ' { i += 1 }
		if i >= len(line) { break }
		if line[i] == '"' {
			j := i + 1
			for j < len(line) && line[j] != '"' { j += 1 }
			append(&out, line[i + 1:j])
			i = j + 1
		} else {
			j := i
			for j < len(line) && line[j] != ' ' { j += 1 }
			append(&out, line[i:j])
			i = j
		}
	}
	return out[:]
}

konsole_exec :: proc(line: string) {
	space := strings.index_byte(line, ' ')
	cmd, rest := line, ""
	if space >= 0 { cmd, rest = line[:space], strings.trim_space(line[space + 1:]) }
	for c in kon.cmds { // commands the game registered (the only ones in Limited mode besides help / clear / close)
		if c.name == cmd {
			args := ks.new_array()
			for a in split_args(rest) { append(&args.items, ks.gc_string(strings.clone(a))) }
			ks.call_callable(&g.interp, c.fn, []ks.Value{args})
			return
		}
	}
	switch cmd {
	case "help":
		if rest != "" {
			for c in kon.cmds { if c.name == rest { konsole_say("%s: %s", c.name, c.help == "" ? "(no description)" : c.help); return } }
			for h in KONSOLE_HELP { if kon.mode == .Debug && strings.has_prefix(h, rest) { konsole_say("%s", h); return } }
			konsole_say("No help for '%s'.", rest)
			return
		}
		if kon.mode == .Debug { for h in KONSOLE_HELP { konsole_say("%s", h) } } else { konsole_say("help | clear | close") }
		for c in kon.cmds { konsole_say("%s%s", c.name, c.help == "" ? "" : fmt.tprintf(" - %s", c.help)) }
		return
	case "clear": clear(&kon.lines); return
	case "close": konsole_set_open(false); return
	}
	if kon.mode != .Debug { konsole_say("Unknown command '%s'. Type help.", cmd); return }
	switch cmd {
	case "fps": konsole_say("%.1f fps", g.fps)
	case "lang":
		if rest == "" {
			konsole_say("language: %s   available: %s", i18n.locale, strings.join(i18n.codes[:], ", ", context.temp_allocator))
		} else if i18n_has_language(rest) { i18n_set_locale(rest); konsole_say("language: %s", rest) } else { konsole_say("Unknown language '%s'.", rest) }
	case "tree":
		start := g.root
		if rest != "" { start = node_get(g.root, rest) }
		if start == nil { konsole_say("No node at '%s'.", rest); return }
		konsole_tree(start, 0, 4)
	case "get":
		a := split_args(rest)
		if len(a) != 2 { konsole_say("usage: get <node path> <property>"); return }
		n := konsole_node(a[0])
		if n == nil { konsole_say("No node at '%s'.", a[0]); return }
		if v, ok := ks.native_get(&g.interp, &n.native, a[1]); ok { konsole_say("%s", ks.to_string(v)) } else { konsole_say("'%s' has no property '%s'.", a[0], a[1]) }
	case "set":
		a := split_args(rest)
		if len(a) < 3 { konsole_say("usage: set <node path> <property> <expression>"); return }
		n := konsole_node(a[0])
		if n == nil { konsole_say("No node at '%s'.", a[0]); return }
		expr := strings.trim_space(rest[strings.index(rest, a[2]):])
		v, err := ks.eval_expression(&g.interp, expr)
		if err != "" { konsole_say("%s", err); return }
		ks.native_set(&g.interp, &n.native, a[1], v, 0)
		if g.interp.failed { konsole_say("%s", g.interp.error); g.interp.failed, g.interp.error = false, "" } else { konsole_say("%s.%s = %s", a[0], a[1], ks.to_string(v)) }
	case "eval":
		if rest == "" { konsole_say("usage: eval <expression>"); return }
		v, err := ks.eval_expression(&g.interp, rest)
		if err != "" { konsole_say("%s", err) } else { konsole_say("%s", ks.to_string(v)) }
	case "scene":
		if rest == "" { konsole_say("current: %s", g.project.main_scene); return }
		g.pending_scene = strings.clone(rest)
	case "reload":
		if vfs.pack != nil { konsole_say("reload works only while developing."); return }
		if r, f := reload_scripts(); r + f == 0 { konsole_say("no scripts to reload") }
	case "pause": g.user_paused = true; audio_pause(true)
	case "resume": g.user_paused = false; audio_pause(false)
	case "quit": g.running = false
	case: konsole_say("Unknown command '%s'. Type help.", cmd)
	}
}

KONSOLE_HELP :: [?]string{
	"help [command]   - this list",
	"clear            - empty the screen (Ctrl+L)",
	"fps              - current frames per second",
	"lang [code]      - show or change the language (xx = pseudo-language)",
	"tree [path]      - the node tree, from the root or a node",
	"get <node> <prop>        - read a property or script variable",
	"set <node> <prop> <expr> - change one, e.g. set Player position Vec2(10, 20)",
	"eval <expr>      - evaluate a KScript expression",
	"scene <file.nscn>        - change scene",
	"reload           - recompile the scripts of the running game (also automatic when a .ks file changes)",
	"pause | resume   - freeze or unfreeze audio and game",
	"quit             - close the game",
}

// A node by path, or by name anywhere in the tree when the path has no `/`.
konsole_node :: proc(path: string) -> ^Node {
	if n := node_get(g.root, path); n != nil { return n }
	if strings.contains_rune(path, '/') { return nil }
	find :: proc(n: ^Node, name: string) -> ^Node {
		if n.name == name && !n.freed { return n }
		for c in n.children { if r := find(c, name); r != nil { return r } }
		return nil
	}
	return find(g.root, path)
}

konsole_tree :: proc(n: ^Node, depth, max_depth: int) {
	if n.freed { return }
	konsole_say("%s%s [%s]%s", strings.repeat("  ", depth, context.temp_allocator), n.name, NODE_KIND_NAMES[n.kind], n.script_path != "" ? fmt.tprintf("  %s", n.script_path) : "")
	if depth >= max_depth && len(n.children) > 0 { konsole_say("%s...", strings.repeat("  ", depth + 1, context.temp_allocator)); return }
	for c in n.children { konsole_tree(c, depth + 1, max_depth) }
}

// ---------------- drawing ----------------

konsole_draw :: proc() {
	if !kon.open || g.renderer == nil { return }
	vw, vh := g.view_size.x, g.view_size.y
	h := vh * 0.55
	SDL.SetRenderDrawColor(g.renderer, 10, 12, 18, 226)
	SDL.RenderFillRect(g.renderer, &SDL.Rect{0, 0, i32(vw), i32(h)})
	SDL.SetRenderDrawColor(g.renderer, 90, 150, 255, 255)
	SDL.RenderFillRect(g.renderer, &SDL.Rect{0, i32(h), i32(vw), 2})
	f := get_font("", int(clamp(vh / 28, 11, 22)))
	pad := f.line_h * 0.4
	input_h := f.line_h + pad * 2
	// the prompt
	prompt := "> "
	shown := string(kon.input[:])
	if konsole_ask_password() {
		prompt = "password: "
		shown = strings.repeat("*", utf8.rune_count(kon.input[:]), context.temp_allocator)
	}
	pl := layout_text(f, fmt.tprintf("%s%s", prompt, shown), .Left, 0)
	draw_layout(Transform2D{x = {1, 0}, y = {0, 1}, o = {pad, h - input_h + pad}}, f, pl, Color{1, 1, 1, 1})
	if int(g.time * 2) % 2 == 0 {
		before := fmt.tprintf("%s%s", prompt, konsole_ask_password() ? strings.repeat("*", utf8.rune_count(kon.input[:kon.cursor]), context.temp_allocator) : string(kon.input[:kon.cursor]))
		cx := pad + line_width(f, before)
		SDL.SetRenderDrawColor(g.renderer, 255, 255, 255, 255)
		SDL.RenderFillRect(g.renderer, &SDL.Rect{i32(cx), i32(h - input_h + pad), 2, i32(f.line_h)})
	}
	// the log, newest at the bottom
	y := h - input_h
	skip := kon.scroll
	for i := len(kon.lines) - 1; i >= 0 && y > 0; i -= 1 {
		if skip > 0 { skip -= 1; continue }
		lay := layout_text(f, kon.lines[i], .Left, vw - pad * 2)
		y -= lay.size.y
		col := Color{0.85, 0.88, 0.95, 1}
		if strings.has_prefix(kon.lines[i], ">") { col = {0.55, 0.8, 1, 1} }
		draw_layout(Transform2D{x = {1, 0}, y = {0, 1}, o = {pad, y}}, f, lay, col)
	}
}

// ---------------- the Konsole singleton in KScript ----------------

konsole_native := ks.Native{class_name = "Konsole", vt = &konsole_vtable}
konsole_vtable := ks.Native_VTable{get = konsole_get, call = konsole_call}

konsole_get :: proc(self: ^ks.Native, name: string) -> (ks.Value, bool) {
	switch name {
	case "enabled": return kon.mode != .Off, true
	case "debug":   return kon.mode == .Debug, true
	case "is_open": return kon.open, true
	}
	return nil, false
}

// With the console Off every call answers "handled" and does nothing: a script written for development exports unchanged.
konsole_call :: proc(it: ^ks.Interp, self: ^ks.Native, name: string, args: []ks.Value) -> (ks.Value, bool) {
	switch name {
	case "register": // Konsole.register("name", callable, "what it does"): the callable receives the arguments as an Array of String
		if kon.mode == .Off { return nil, true }
		if len(args) < 2 { return nil, true }
		cname, ok1 := args[0].(string)
		fn, ok2 := args[1].(^ks.Callable)
		if !ok1 || !ok2 || cname == "" || strings.contains_any(cname, " \t\"") { konsole_say("register: needs a name without spaces and a function"); return nil, true }
		help := ""
		if len(args) > 2 { if h, ok := args[2].(string); ok { help = h } }
		for n in BUILTIN_DEBUG { if n == cname { konsole_say("register: '%s' is an engine command", cname); return nil, true } }
		for &c in kon.cmds { if c.name == cname { c.fn, c.help = fn, strings.clone(help); return nil, true } }
		append(&kon.cmds, Konsole_Command{strings.clone(cname), strings.clone(help), fn})
	case "print":
		if kon.mode == .Off || len(args) == 0 { return nil, true }
		parts := make([dynamic]string, context.temp_allocator)
		for a in args { append(&parts, ks.to_string(a)) }
		konsole_log(strings.join(parts[:], " ", context.temp_allocator), true)
	case "run": // Konsole.run("lang es"): the same as typing it (with the permissions of the current mode)
		if kon.mode == .Off || len(args) != 1 { return nil, true }
		if line, ok := args[0].(string); ok { konsole_exec(strings.trim_space(line)) }
	case "open":   konsole_set_open(true); return nil, true
	case "close":  konsole_set_open(false); return nil, true
	case "toggle": konsole_set_open(!kon.open); return nil, true
	case: return nil, kon.mode == .Off // unknown names are errors only when the console is on
	}
	return nil, true
}

_ :: strconv
