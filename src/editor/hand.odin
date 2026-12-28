package editor

import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:unicode/utf8"
import mu "vendor:microui"
import SDL "vendor:sdl2"
import "../engine"

// NUVIA_EDITOR_HAND=<file>: a hand that uses the editor as a person would, for tests. It has its own pointer and keyboard: the
// real ones do nothing meanwhile, and NUVIA_HIDDEN=1 keeps the window out of sight. One step per line:
//
//   click <where>     dclick <where>     rclick <where>     move <where>     wheel <where> <notches>
//   drag <where> <where> ...             through all of them, with the button held
//   key ctrl+shift+s      text hello      wait 10 (frames)      wait 1.5s      write notes.ks <text>      remove notes.ks
//   compose ni        letters that are being made with several keys, as in Chinese; the next `text` is what they end up as
//   expect [not] status|screen|scene|selected|doc|copied|file:<path> <text>      what is there has that text
//   until ...                                          the same, but it may take a while: up to 20 s
//   away              another window is in front
//   back              the window is in front again, after having been in another program
//   close             the button that closes the window
//   copy <text>       it has been copied in another program
//   drop <where> <file> ...      files that are dragged from a folder of the system
//   copyfile <file> <file>       makes a copy
//   size <w> <h>      the window has these pixels
//   say               the status, the selected node and the scene, to see what happened
//   shot <png>        quit
//   closed            the editor is not there any more: it can only be the last one
//
// A click takes more words: ctrl, shift, alt.
// A file is of the project; "~/a.png" is out of it, in the folder of NUVIA_EDITOR_USER.
// <where>: 120,300 | tree:Slime1/Body | file:main.nscn | a text that is written there: "Play scene". With +x,+y at the end, that
// far from its middle. In a text, \n, \t and \" as in KScript. When something is not as expected the editor ends with an error.

@(private = "file")
Hand :: struct {
	on:      bool,
	steps:   []string,
	at:      int,             // the step it is in
	todo:    [dynamic]Motion, // what is left of it, one for each frame
	mouse:   [2]i32,          // in window pixels
	buttons: u32,
	held:    SDL.Keymod,      // Ctrl, Shift and Alt
	copied:  string,          // it has a clipboard of its own too
	seen:    [dynamic]Seen,   // what is written on the screen, in the order it was drawn
	texts:   virtual.Arena,   // of `seen`
	failed:  int,
	until:   u64,
	patience: u64, // when it stops waiting for something
	lost:     bool, // it never came: the rest makes no sense without it
}

@(private = "file")
Motion :: struct {
	kind:   enum { Wait, Move, Down, Up, Key, Text, Compose, Wheel, Drop },
	at:     [2]i32,
	button: u8,
	clicks: u8,
	sym:    SDL.Keycode,
	mod:    SDL.Keymod,
	text:   string,
	wheel:  i32,
}

@(private = "file")
Seen :: struct { text: string, r: mu.Rect }

@(private = "file")
hand: Hand
@(private = "file")
HAND_ID :: 0x4E55 // events with this id are ours

hand_start :: proc(path: string) {
	data, ok := engine.read_file(path)
	if !ok { fmt.eprintfln("cannot read %s", path); os.exit(2) }
	hand = {on = true, steps = strings.split_lines(string(data)), mouse = {-1, -1}}
}

hand_drives :: proc() -> bool { return hand.on }

hand_copied :: proc() -> string { return hand.copied }
hand_copies :: proc(text: string) { engine.set_text(&hand.copied, text) }

// What SDL would say of the pointer.
hand_mouse :: proc() -> (x, y: i32, buttons: u32) { return hand.mouse.x, hand.mouse.y, hand.buttons }

// The person at the computer does not take part.
hand_ignores :: proc(e: ^SDL.Event) -> bool {
	if !hand.on { return false }
	#partial switch e.type {
	case .MOUSEMOTION:                       return e.motion.which != HAND_ID
	case .MOUSEBUTTONDOWN, .MOUSEBUTTONUP:   return e.button.which != HAND_ID
	case .MOUSEWHEEL:                        return e.wheel.which != HAND_ID
	case .KEYDOWN, .KEYUP:                   return e.key.windowID != HAND_ID
	case .TEXTINPUT:                         return e.text.windowID != HAND_ID
	case .TEXTEDITING:                       return e.edit.windowID != HAND_ID
	case .DROPFILE, .DROPTEXT, .DROPCOMPLETE: return e.drop.windowID != HAND_ID
	case .WINDOWEVENT:                       return e.window.windowID != HAND_ID && (e.window.event == .FOCUS_GAINED || e.window.event == .FOCUS_LOST)
	}
	return false
}

hand_before_frame :: proc() {
	if !hand.on { return }
	defer { clear(&hand.seen); virtual.arena_free_all(&hand.texts) } // what comes now is another picture
	ed.ui.told = proc(text: string, r: mu.Rect) { append(&hand.seen, Seen{strings.clone(text, virtual.arena_allocator(&hand.texts)), r}) }
	if SDL.GetTicks64() < hand.until { return }
	for len(hand.todo) == 0 {
		if hand.at >= len(hand.steps) { ed.quit = true; return }
		line := strings.trim_space(hand.steps[hand.at])
		hand.at += 1
		if line != "" && line[0] != '#' { if problem := hand_step(line); problem != "" { hand_fails(problem) } }
		if ed.quit { return }
	}
	m := hand.todo[0]
	ordered_remove(&hand.todo, 0)
	hand_does(m)
}

// The editor closes: because the hand has nothing else to do, or because it was told to. Then all that may be left is `closed`.
hand_over :: proc() {
	if !hand.on { return }
	for hand.at < len(hand.steps) {
		line := strings.trim_space(hand.steps[hand.at])
		hand.at += 1
		if line != "" && line[0] != '#' && line != "closed" { hand_fails("the editor closed before this"); break }
	}
	if hand.failed > 0 { fmt.printfln("HAND: %d things were not as expected", hand.failed); os.exit(1) }
	fmt.println("HAND: all as expected")
}

@(private = "file")
hand_fails :: proc(what: string) {
	hand.failed += 1
	fmt.printfln("HAND: line %d: %s", hand.at, what)
	if hand.lost { hand.at = len(hand.steps) }
}

@(private = "file")
hand_does :: proc(m: Motion) {
	e: SDL.Event
	bit := m.button > 0 ? u32(1) << (m.button - 1) : 0
	hand_holds(m.mod)
	switch m.kind {
	case .Wait: return
	case .Move:
		e.motion = {type = .MOUSEMOTION, which = HAND_ID, state = hand.buttons, x = m.at.x, y = m.at.y, xrel = m.at.x - hand.mouse.x, yrel = m.at.y - hand.mouse.y}
		hand.mouse = m.at
	case .Down, .Up:
		if m.kind == .Down { hand.buttons |= bit } else { hand.buttons &~= bit }
		e.button = {type = m.kind == .Down ? .MOUSEBUTTONDOWN : .MOUSEBUTTONUP, which = HAND_ID, button = m.button, clicks = m.clicks, x = hand.mouse.x, y = hand.mouse.y}
	case .Wheel: e.wheel = {type = .MOUSEWHEEL, which = HAND_ID, y = m.wheel}
	case .Key:
		for down in ([]bool{true, false}) {
			e.key = {type = down ? .KEYDOWN : .KEYUP, windowID = HAND_ID, keysym = {sym = m.sym, scancode = SDL.GetScancodeFromKey(m.sym), mod = m.mod}}
			SDL.PushEvent(&e)
		}
		return
	case .Text:
		for r, i in m.text { // one letter each time, as a keyboard does
			e = {}
			e.text.type, e.text.windowID = .TEXTINPUT, HAND_ID
			copy(e.text.text[:], m.text[i:i + utf8.rune_size(r)])
			SDL.PushEvent(&e)
		}
		return
	case .Compose:
		e.edit.type, e.edit.windowID = .TEXTEDITING, HAND_ID
		copy(e.edit.text[:len(e.edit.text) - 1], m.text)
	case .Drop:
		rest := m.text
		for path in strings.split_lines_iterator(&rest) {
			theirs := ([^]u8)(SDL.malloc(len(path) + 1)) // whoever gets it frees it
			copy(theirs[:len(path)], path)
			theirs[len(path)] = 0
			e.drop = {type = .DROPFILE, windowID = HAND_ID, file = cstring(theirs)}
			SDL.PushEvent(&e)
		}
		e.drop = {type = .DROPCOMPLETE, windowID = HAND_ID}
	}
	SDL.PushEvent(&e)
}

// Ctrl, Shift and Alt go down before what is done with them, and up in the frame after it.
@(private = "file")
hand_holds :: proc(mod: SDL.Keymod) {
	KEYS := [?]struct{ flag: SDL.KeymodFlag, sym: SDL.Keycode }{{.LCTRL, .LCTRL}, {.LSHIFT, .LSHIFT}, {.LALT, .LALT}}
	for k in KEYS {
		if (k.flag in mod) == (k.flag in hand.held) { continue }
		e: SDL.Event
		e.key = {type = k.flag in mod ? .KEYDOWN : .KEYUP, windowID = HAND_ID, keysym = {sym = k.sym, scancode = SDL.GetScancodeFromKey(k.sym), mod = mod}}
		SDL.PushEvent(&e)
	}
	hand.held = mod
}

@(private = "file")
hand_step :: proc(line: string) -> (problem: string) {
	words, after := hand_words(line)
	rest := after[0]
	press :: proc(button, clicks: u8, mod: SDL.Keymod) {
		append(&hand.todo, Motion{kind = .Down, button = button, clicks = clicks, mod = mod}, Motion{kind = .Up, button = button, clicks = clicks, mod = mod})
	}
	settle :: proc() { append(&hand.todo, Motion{}, Motion{}, Motion{}) }
	switch words[0] {
	case "click", "dclick", "rclick", "move":
		if len(words) < 2 { return "where?" }
		at, why := hand_where(words[1])
		if why != "" { return why }
		append(&hand.todo, Motion{kind = .Move, at = at}, Motion{})
		mod: SDL.Keymod
		for w in words[2:] {
			switch w {
			case "ctrl":  mod += {.LCTRL}
			case "shift": mod += {.LSHIFT}
			case "alt":   mod += {.LALT}
			case: return fmt.tprintf("there is no key %s", w)
			}
		}
		switch words[0] {
		case "click":  press(SDL.BUTTON_LEFT, 1, mod)
		case "rclick": press(SDL.BUTTON_RIGHT, 1, mod)
		case "dclick": press(SDL.BUTTON_LEFT, 1, mod); press(SDL.BUTTON_LEFT, 2, mod)
		}
		settle()
	case "drag":
		if len(words) < 3 { return "from where, and to where?" }
		from, why := hand_where(words[1])
		if why != "" { return why }
		append(&hand.todo, Motion{kind = .Move, at = from}, Motion{}, Motion{kind = .Down, button = SDL.BUTTON_LEFT, clicks = 1})
		for w in words[2:] {
			to: [2]i32
			if to, why = hand_where(w); why != "" { return why }
			for i in i32(1) ..= 5 { append(&hand.todo, Motion{kind = .Move, at = from + (to - from) * i / 5}) }
			from = to
		}
		append(&hand.todo, Motion{}, Motion{kind = .Up, button = SDL.BUTTON_LEFT, clicks = 1})
		settle()
	case "wheel":
		if len(words) < 3 { return "where, and how much?" }
		at, why := hand_where(words[1])
		if why != "" { return why }
		append(&hand.todo, Motion{kind = .Move, at = at}, Motion{}, Motion{kind = .Wheel, wheel = i32(strconv.parse_int(words[2]) or_else 0)})
		settle()
	case "key":
		m := Motion{kind = .Key}
		names := strings.split(rest, "+", context.temp_allocator)
		for name, i in names {
			if i < len(names) - 1 {
				switch name {
				case "ctrl":  m.mod += {.LCTRL}
				case "shift": m.mod += {.LSHIFT}
				case "alt":   m.mod += {.LALT}
				case: return fmt.tprintf("there is no key %s", name)
				}
			} else {
				m.sym = SDL.GetKeyFromName(strings.clone_to_cstring(name, context.temp_allocator))
				if m.sym == .UNKNOWN { return fmt.tprintf("there is no key %s", name) }
			}
		}
		append(&hand.todo, m)
		settle()
	case "text":
		append(&hand.todo, Motion{kind = .Text, text = strings.clone(hand_text(rest))})
		settle()
	case "compose":
		append(&hand.todo, Motion{kind = .Compose, text = strings.clone(hand_text(rest))})
		settle()
	case "wait":
		if strings.has_suffix(rest, "s") { hand.until = SDL.GetTicks64() + u64(1000 * (strconv.parse_f64(rest[:len(rest) - 1]) or_else 1)); append(&hand.todo, Motion{}) } else {
			for _ in 0 ..< (strconv.parse_int(rest) or_else 1) { append(&hand.todo, Motion{}) }
		}
	case "away", "back", "close":
		e: SDL.Event
		e.window = {type = .WINDOWEVENT, windowID = HAND_ID, event = words[0] == "away" ? .FOCUS_LOST : words[0] == "back" ? .FOCUS_GAINED : .CLOSE}
		SDL.PushEvent(&e)
		settle()
	case "copy": hand_copies(hand_text(rest))
	case "drop":
		if len(words) < 3 { return "where, and which files?" }
		at, why := hand_where(words[1])
		if why != "" { return why }
		paths := make([dynamic]string, context.temp_allocator)
		for w in words[2:] { append(&paths, whole_path(hand_path(w))) }
		append(&hand.todo, Motion{kind = .Move, at = at}, Motion{kind = .Drop, text = strings.join(paths[:], "\n")})
		settle()
	case "copyfile":
		if len(words) < 3 { return "which file, and where to?" }
		os.make_directory_all(parent_dir(hand_path(words[2])))
		if !engine.copy_file_whole(hand_path(words[1]), hand_path(words[2])) { return fmt.tprintf("cannot copy %s", words[1]) }
	case "size":
		if len(words) < 3 { return "how wide, and how high?" }
		SDL.SetWindowSize(engine.g.window, i32(strconv.parse_int(words[1]) or_else 1440), i32(strconv.parse_int(words[2]) or_else 860))
		settle()
	case "shot": save_shot(rest)
	case "write":
		if len(words) < 2 { return "which file?" }
		path := hand_path(words[1])
		os.make_directory_all(parent_dir(path))
		if !engine.write_file_whole(path, transmute([]u8)hand_text(after[1])) { return fmt.tprintf("cannot write %s", words[1]) }
	case "remove": os.remove(hand_path(rest))
	case "quit": hand.at = len(hand.steps)
	case "closed": return "the editor is still open"
	case "say":
		fmt.printfln("status: %s\nselected: %s\nscene %s%s:\n%s", ed.status, hand_selected(), ed.scene_path, ed.dirty ? " (not saved)" : "", hand_scene())
	case "until":
		problem = hand_step(strings.concatenate({"expect ", rest}, context.temp_allocator))
		now := SDL.GetTicks64()
		if hand.patience == 0 { hand.patience = now + 20_000 }
		if problem == "" { hand.patience = 0; return }
		if now > hand.patience { hand.lost = true; return }
		hand.at -= 1 // the same one again
		append(&hand.todo, Motion{})
		return ""
	case "expect":
		if len(words) < 3 { return "what?" }
		not := words[1] == "not"
		what, want := words[not ? 2 : 1], hand_text(after[not ? 2 : 1])
		is: string
		switch {
		case what == "status":   is = ed.status
		case what == "selected": is = hand_selected()
		case what == "scene":    is = hand_scene()
		case what == "screen":   is = hand_screen()
		case what == "doc":      is = ed.doc != nil ? doc_text(ed.doc) : ""
		case what == "copied":   is = hand.copied
		case strings.has_prefix(what, "file:"):
			data, _ := engine.read_file(hand_path(what[5:]), context.temp_allocator)
			is = string(data)
		case: return fmt.tprintf("there is no %s", what)
		}
		right := what == "selected" ? is == want : strings.contains(is, want)
		if right == not { return fmt.tprintf("%s: %s%q, and it is %q", what, not ? "not " : "", want, is) }
	case: return fmt.tprintf("there is no step called %s", words[0])
	}
	return ""
}

@(private = "file")
hand_path :: proc(word: string) -> string { return strings.has_prefix(word, "~/") ? fmt.tprintf("%s/%s", selftest_user(), word[2:]) : project_path(word) }

// The words of a step, and what comes after each one. A word between quotes may have spaces.
@(private = "file")
hand_words :: proc(line: string) -> (all, rests: []string) {
	words, after := make([dynamic]string, context.temp_allocator), make([dynamic]string, context.temp_allocator)
	for i := 0; i < len(line); {
		if line[i] == ' ' { i += 1; continue }
		from, quoted := i, false
		for i < len(line) && (quoted || line[i] != ' ') { if line[i] == '"' { quoted = !quoted }; i += 1 }
		word := line[from:i]
		if len(word) >= 2 && word[0] == '"' && word[len(word) - 1] == '"' { word = word[1:len(word) - 1] }
		append(&words, word)
		append(&after, strings.trim_space(line[i:]))
	}
	return words[:], after[:]
}

@(private = "file")
hand_text :: proc(s: string) -> string {
	t := s
	if len(t) >= 2 && t[0] == '"' && t[len(t) - 1] == '"' { t = t[1:len(t) - 1] }
	t, _ = strings.replace_all(t, `\n`, "\n", context.temp_allocator)
	t, _ = strings.replace_all(t, `\t`, "\t", context.temp_allocator)
	t, _ = strings.replace_all(t, `\"`, "\"", context.temp_allocator)
	return t
}

@(private = "file")
hand_where :: proc(word: string) -> (at: [2]i32, problem: string) {
	name, away := word, [2]i32{}
	pair :: proc(s: string) -> (p: [2]i32, ok: bool) {
		comma := strings.index_byte(s, ',')
		if comma < 0 { return }
		x := strconv.parse_int(strings.trim_prefix(s[:comma], "+")) or_return
		y := strconv.parse_int(strings.trim_prefix(s[comma + 1:], "+")) or_return
		return {i32(x), i32(y)}, true
	}
	if p, ok := pair(name); ok { at = p } else {
		for i := len(name) - 1; i > 0; i -= 1 {
			if name[i] != '+' && name[i] != '-' { continue }
			if far, is_pair := pair(name[i:]); is_pair { name, away = name[:i], far; break }
		}
		rect: mu.Rect
		found: bool
		switch {
		case strings.has_prefix(name, "tree:"):
			n := name[5:] == "." ? scene_root() : engine.node_get(scene_root(), name[5:])
			for row, i in ed.tree_rows { if n != nil && row.node == n { rect, found = long_row(ed.tree_list, i), long_seen(ed.tree_list, i) } }
		case strings.has_prefix(name, "file:"): for row, i in ed.files_shown { if row.path == name[5:] { rect, found = long_row(ed.files_list, i), long_seen(ed.files_list, i) } }
		case: rect, found = hand_written(hand_text(name))
		}
		if !found { return {}, fmt.tprintf("%s is not on the screen", word) }
		at = {rect.x + rect.w / 2, rect.y + rect.h / 2} + away
	}
	s := max(ed.ui.scale, 1)
	return {i32(f32(at.x) * s), i32(f32(at.y) * s)}, ""
}

// Where a text is, in what was drawn last: what is on top goes after what is below.
@(private = "file")
hand_written :: proc(text: string) -> (r: mu.Rect, found: bool) {
	exact: bool
	for it in hand.seen {
		if it.text == text || (!exact && strings.contains(it.text, text)) {
			exact ||= it.text == text
			r, found = it.r, true
		}
	}
	return
}

@(private = "file")
hand_screen :: proc() -> string {
	sb := strings.builder_make(context.temp_allocator)
	for it in hand.seen { strings.write_string(&sb, it.text); strings.write_byte(&sb, '\n') }
	return strings.to_string(sb)
}

@(private = "file")
hand_scene :: proc() -> string { return scene_root() == nil ? "" : engine.scene_to_string(scene_root(), context.temp_allocator) }

// "Slime1/Body, Box": from the scene's root, which is "."
@(private = "file")
hand_selected :: proc() -> string {
	name :: proc(n: ^Node) -> string { return n == nil ? "nothing" : n == scene_root() ? "." : engine.node_own_path(scene_root(), n) }
	if len(sel_multi) == 0 { return name(ed.selected) }
	sb := strings.builder_make(context.temp_allocator)
	for n, i in sel_multi { if i > 0 { strings.write_string(&sb, ", ") }; strings.write_string(&sb, name(n)) }
	return strings.to_string(sb)
}
