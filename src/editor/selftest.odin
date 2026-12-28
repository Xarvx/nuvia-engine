package editor

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "../engine"

// Checks that run inside the real editor, each one asked with an environment variable. None needs a mouse or touches what is
// of the user. NUVIA_EDITOR_SHOT=<png> saves a picture of the window after NUVIA_EDITOR_SHOT_FRAMES (40) and quits.

@(private = "file")
Selftest :: struct {
	shot:   string,
	shot_at: int,
	frame:  int,
}

@(private = "file")
st: Selftest

@(private = "file")
env :: proc(name: string) -> string { return os.get_env(fmt.tprintf("NUVIA_EDITOR_%s", name), context.temp_allocator) }

// Before the first frame. Gives whether the editor may sleep while nothing happens: these checks count frames.
selftest_start :: proc() -> (may_sleep: bool) {
	st = {shot = strings.clone(env("SHOT")), shot_at = strconv.parse_int(env("SHOT_FRAMES")) or_else 40}
	if v := env("HAND"); v != "" { hand_start(v) }
	if v := env("SCRIPT"); v != "" { open_script(v) }
	if env("TAB") == "text" { ed.tab = .Text }
	if env("LIVE_FAKE") != "" { ed.console_tab = 3; live_sel = 2 }
	if env("EXPORT") != "" && texts_ready() { for kind in Table_Kind { texts_export(kind) }; ed.quit = true } // write the exchange files
	if env("CHECK") != "" && texts_ready() { ed.tab = .Text; check_open() } // open the text check
	if v := env("IMPORT"); v != "" && texts_ready() { ed.tab = .Text; texts_import(v) } // open the import preview
	return st.shot == "" && !hand_drives() && env("NOIDLE") == ""
}

// A variable of these is set: whoever started the editor is a test, not a person.
selftest_wanted :: proc() -> bool {
	@(static) known, wanted: bool
	if known { return wanted }
	known = true
	all, _ := os.environ(context.temp_allocator)
	for v in all { wanted ||= strings.has_prefix(v, "NUVIA_EDITOR_") }
	return wanted
}

// NUVIA_EDITOR_USER=<folder>: where a test keeps what is of the user. Without it nothing is read nor written.
selftest_user :: proc() -> string { return env("USER") }

// The bin of the tests: the one of the system is not theirs.
selftest_bin :: proc(path: string) -> bool {
	bin := fmt.tprintf("%s/bin", selftest_user() != "" ? selftest_user() : ".")
	os.make_directory_all(bin)
	return os.rename(path, fmt.tprintf("%s/%s", bin, base_name(path))) == nil
}

selftest_before_frame :: proc() {
	if st.frame > 5 { hand_before_frame() }
	switch st.frame {
	case 3:
		if env("MULTITEST") != "" { multi_selftest(); ed.quit = true }
	case 4:
		if env("LOGTEST") != "" { ed.log_text = strings.clone("Nuvia ready. Use arrows/WASD.\nwarning: texture missing: coin.png\nmain.ks:9: error: cannot add Vec2 and String\nplayer.ks:3: runtime error: division by zero\nframe 300 ok\n") }
	case 5:
		if n := selftest_node("COLORPICK"); n != nil { ed.selected = n; cp_selftest = true } // open its colour picker
		if v := env("VAROPEN"); v != "" { var_open[strings.clone(v)] = true } // show the language versions of this file
		if env("UNDOTEST") != "" { undo_selftest() }
		if v := strings.split(env("PLAYDBG"), ":", context.temp_allocator); len(v) == 2 { // "script.ks:line": breakpoint there, open it and Play
			open_script(v[0]); dbg_set(strings.clone(v[0]), (strconv.parse_int(v[1]) or_else 1) - 1, true); dbg_save_breaks(); play(main = true)
		}
		if v := env("SEARCH"); v != "" { search_open(v) }
		if env("NODEMENU") != "" { ed.open_node_menu = true }
	case 8:
		propdrop_selftest()
		if v := env("TEXTSEL"); v != "" && ed.tab == .Text { texts_choose({v, "", tr.table.languages[0]}, false) } // the key of a text
		if n := selftest_node("OUTLINE"); n != nil { outline_selftest(n) }
	case 10:
		if env("G3TEST") != "" { ed.tab = .Scene; ed.view3d = true; g3_selftest() }
	}
}

selftest_after_frame :: proc() {
	st.frame += 1
	if st.shot != "" && st.frame == st.shot_at { save_shot(st.shot); ed.quit = true }
}

// The node of the open scene that a variable names.
@(private = "file")
selftest_node :: proc(name: string) -> ^Node {
	path := env(name)
	return path != "" && scene_root() != nil ? engine.node_get(scene_root(), path) : nil
}

// NUVIA_EDITOR_PROPDROP="Node:prop[:ctrl]": drops a property at the middle of the code.
@(private = "file")
propdrop_selftest :: proc() {
	parts := strings.split(env("PROPDROP"), ":", context.temp_allocator)
	if len(parts) < 2 || ed.doc == nil { return }
	n := engine.node_get(scene_root(), parts[0])
	if n == nil { return }
	ed.selected = n
	r := code_rect()
	script_drop_prop(n, parts[1], r.x + 200, r.y + 40, len(parts) > 2)
	fmt.printfln("property rects seen: %d", len(pd.rects_prev))
}

// NUVIA_EDITOR_UNDOTEST: three edits, undone and done again, must give the same texts.
@(private = "file")
undo_selftest :: proc() {
	texts: [4]string
	texts[0] = engine.scene_to_string(scene_root())
	if ed.selected.kind == .Node && len(ed.selected.children) > 0 { ed.selected = ed.selected.children[0] } // one that can move
	for i in 1 ..= 3 {
		if engine.is_3d(ed.selected) { ed.selected.pos3.x += f32(i) } else { ed.selected.position.x += f32(i) }
		mark_changed(true); commit_if_idle_now()
		texts[i] = engine.scene_to_string(scene_root())
	}
	ok := texts[0] != texts[3]
	same :: proc(want: string, what: string, i: int) -> bool {
		got := engine.scene_to_string(scene_root(), context.temp_allocator)
		if got != want { fmt.printfln("%s to %d gives\n%s\nand not\n%s", what, i, got, want) }
		return got == want
	}
	for i := 2; i >= 0; i -= 1 { do_undo(); ok &&= same(texts[i], "undo", i) }
	for i in 1 ..= 3 { do_redo(); ok &&= same(texts[i], "redo", i) }
	fmt.println("UNDOTEST", ok ? "OK" : "FAILED", "undo", len(ed.history.back), "redo", len(ed.history.forth))
}
