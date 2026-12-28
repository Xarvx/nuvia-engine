package tests

import "core:fmt"
import "core:math"
import "core:os"
import "core:strings"
import "core:testing"
import "../src/editor"
import "../src/engine"

// What can be chosen of the editor: its colours, what it remembers, and what it keeps in case it closes by accident.

@(private = "file")
light_of :: proc(c: [4]u8) -> f64 {
	part :: proc(x: u8) -> f64 { v := f64(x) / 255; return v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4) }
	return 0.2126 * part(c.r) + 0.7152 * part(c.g) + 0.0722 * part(c.b)
}

// How well one is seen over the other: from 1, that is not at all, to 21.
@(private = "file")
contrast :: proc(a, b: [4]u8) -> f64 { x, y := light_of(a), light_of(b); return (max(x, y) + 0.05) / (min(x, y) + 0.05) }

@(test)
the_colors_of_the_editor_can_be_read :: proc(t: ^testing.T) {
	backs := [?][4]u8{editor.C_BG, editor.C_BG_DEEP, editor.C_BG_RAISED}
	Seen :: struct { c: [4]u8, least: f64 }
	for theme in editor.Theme {
		for a, i in editor.ACCENTS {
			see :: proc(c: [4]u8, theme: editor.Theme, i: int) -> [4]u8 { return editor.seen_as(c, theme, i) }
			for back in backs {
				under := see(back, theme, i)
				for x in ([?]Seen{{editor.C_TEXT, 7}, {editor.C_TEXT_DIM, 3.5}, {editor.C_ACCENT, 1.7}, {editor.C_LINK, 3.4}, {editor.C_OK, 2.4}, {editor.C_WARN, 2.4}, {editor.C_ERR, 3}}) {
					k := contrast(see(x.c, theme, i), under)
					testing.expectf(t, k >= x.least, "%v, %v: %v over %v is %.2f", theme, a.name, x.c, back, k)
				}
			}
			// what is chosen has the letters of all the rest over it
			chosen := contrast(see(editor.C_TEXT, theme, i), see(editor.C_ACCENT_BG, theme, i))
			testing.expectf(t, chosen >= 5, "%v, %v: the letters of what is chosen are %.2f", theme, a.name, chosen)
			testing.expect(t, see({10, 20, 30, 77}, theme, i).a == 77)
		}
	}
	// as they are written in the code when nothing else is asked for
	for c in ([?][4]u8{editor.C_BG, editor.C_TEXT, editor.C_ACCENT, editor.C_ERR, {1, 2, 3, 4}}) { testing.expect_value(t, editor.paint(c), c) }
}

@(test)
what_the_editor_remembers :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		defer editor.prefs = editor.PREFS_FIRST
		p := &editor.prefs
		editor.prefs_say("ui_scale = 1.5\nletters = 99\ntheme = light\naccent = of my own\ncode_font=medium\nfield_edit = double\nfield_select = off\ngrid = 16\nwhat is this\n = 3\ncode_cell = many\nautosave = minute\n")
		testing.expect_value(t, p^, editor.Prefs{size = 3, letters = 21, theme = 1, accent = 0, code = 11, code_weight = 1, offers = 1, pairs = 1, number_click = 1, whole = 0, grid = 3, autosave = 2, reopen = 1})
		editor.prefs_say("ui_scale = 1.00\nletters = -4\ngrid = off\naccent = violet")
		testing.expect(t, p.size == 0 && p.letters == 12 && p.grid == 0 && editor.ACCENTS[p.accent].name == "Violet")
		for &r in editor.PREFS {
			if r.key == "" { continue }
			at := editor.pref_value(&r, p)
			testing.expectf(t, r.names == nil || r.seen == nil || len(r.names) == len(r.seen), "%s: each value has its name", r.key)
			switch r.key {
			case "ui_scale": for x, i in editor.UI_SCALES { testing.expect_value(t, r.names[i], fmt.tprintf("%.2f", x)) }
			case "grid":     for x, i in editor.SNAP_VALUES { testing.expect_value(t, r.names[i], x == 0 ? "off" : fmt.tprint(int(x))) }
			}
			testing.expect(t, uintptr(at) >= uintptr(p) && uintptr(at) < uintptr(p) + size_of(editor.Prefs))
		}
	})
}

@(test)
what_is_not_saved_can_be_read_again :: proc(t: ^testing.T) {
	list := []editor.Unsaved{{"a file with spaces.ks", "one\ntwo 14\n"}, {"empty.ks", ""}, {"art/ñandú.nscn", "[Node2D] Main"}}
	text := editor.unsaved_write(list)
	again := editor.unsaved_read(text)
	if !testing.expect_value(t, len(again), 3) { return }
	for u, i in list { testing.expect_value(t, again[i], u) }
	for cut in 0 ..= len(text) { // the disk was full, or the power went off
		for u, i in editor.unsaved_read(text[:cut]) { testing.expect_value(t, u, list[i]) }
	}
	testing.expect_value(t, len(editor.unsaved_read("nothing of ours\nmain.ks -3\nmain.ks 99999999999999999999\n")), 0)
	// it may have come with somebody else's project: only what is inside of this one
	for path in ([]string{"../out.ks", "/etc/out.ks", "C:/out.ks", "a/../../out.ks", "a\\..\\..\\out.ks", "//server/out.ks", "..", "a.ks:other"}) {
		testing.expectf(t, len(editor.unsaved_read(editor.unsaved_write({{path, "x"}}))) == 0, "%s", path)
	}
}

@(private = "file")
disk_text :: proc(path: string) -> string { data, _ := os.read_entire_file(fmt.tprintf("build/test_project/%s", path), context.temp_allocator); return string(data) }

@(test)
the_editor_was_closed_by_accident :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		SCENE :: "[Node2D] Main\n    [Label] Words\n        text = \"as saved\"\n"
		open_project({"main.nscn", SCENE}, {"a.ks", "extends Node\n"}, {"b.ks", "extends Node\n"}, {"lang/game.nlf", "languages = en, es\n\n[hi]\nen = Hi\nes = Hola\n"})
		os.remove_all("build/test_project/.nuvia")
		testing.expect(t, editor.open_scene("main.nscn"))
		ask := &editor.mn.ask
		editor.unsaved_ask()
		testing.expect(t, ask^ == .None)

		// one that is as it is on disk now, and another one with three things that are not
		put :: proc(name: string, list: []editor.Unsaved) { os.make_directory_all("build/test_project/.nuvia"); _ = os.write_entire_file(fmt.tprintf("build/test_project/.nuvia/%s", name), transmute([]byte)editor.unsaved_write(list)) }
		put("unsaved-4000001.txt", {{"a.ks", "extends Node\r\n\n"}})
		put("unsaved-4000002.txt", {
			{"main.nscn", strings.concatenate({SCENE, "    [Node2D] New\n"}, context.temp_allocator)},
			{"a.ks", "extends Node\nvar mine = 1\n"}, {"b.ks", "extends Node\n"},
			{"gone.ks", "extends Node\n# its file is not there\n"},
			{"lang/game.nlf", "languages = en, es\n\n[hi]\nen = Hi there\nes = Hola\n"},
		})
		editor.unsaved_ask()
		testing.expect(t, ask^ == .Not_Saved && editor.mn.ask_path == "unsaved-4000002.txt")
		for word in ([]string{"main.nscn", "a.ks", "gone.ks", "lang/game.nlf"}) { testing.expectf(t, strings.contains(editor.mn.ask_text, word), "%s: %s", word, editor.mn.ask_text) }
		testing.expect(t, !strings.contains(editor.mn.ask_text, "b.ks") && !os.exists("build/test_project/.nuvia/unsaved-4000001.txt"))

		editor.unsaved_bring("unsaved-4000002.txt")
		testing.expect(t, editor.ed.dirty && engine.node_get(editor.scene_root(), "New") != nil)
		a := editor.find_doc("a.ks")
		testing.expect(t, a != nil && editor.doc_dirty(a) && editor.doc_text(a) == "extends Node\nvar mine = 1\n")
		testing.expect(t, editor.texts_dirty() && strings.contains(editor.tr.history.now, "Hi there") && os.exists("build/test_project/gone.ks"))
		testing.expect(t, !os.exists("build/test_project/.nuvia/unsaved-4000002.txt"))
		// here it is kept again, now by this one, and it can be undone
		own := fmt.tprintf("build/test_project/.nuvia/unsaved-%d.txt", os.get_pid())
		testing.expect(t, os.exists(own) && disk_text(".nuvia/.gitignore") == "*\n")
		editor.do_undo(); editor.doc_undo(a)
		testing.expect(t, !editor.ed.dirty || engine.node_get(editor.scene_root(), "New") == nil)
		testing.expect(t, !editor.doc_dirty(a) && editor.doc_text(a) == "extends Node\n")
		editor.keep_end()
		testing.expect(t, !os.exists(own))
		os.remove_all("build/test_project/.nuvia")
		editor.texts_close()
		close_project()
	})
}

@(test)
a_project_opens_as_it_was_left :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		files := [][2]string{{"main.nscn", "[Node2D] Main\n"}, {"level.nscn", "[Node3D] Level\n"}, {"old.nscn", "[Node2D] Old\n"}, {"a.ks", "extends Node\n\n# three\n"}, {"b.ks", "extends Node\n"}, {"old.ks", "extends Node\n"}}
		open_project(..files)
		os.remove_all("build/test_project/.nuvia")
		testing.expect(t, !editor.left_open()) // nobody was here
		for s in ([]string{"main.nscn", "old.nscn", "level.nscn"}) { testing.expect(t, editor.open_scene(s)) }
		for s in ([]string{"a.ks", "old.ks", "b.ks"}) { editor.open_script(s) }
		editor.cursor_to(editor.find_doc("a.ks"), {2, 3})
		editor.ed.doc = editor.find_doc("a.ks")
		editor.keep_end()
		close_project()

		os.remove("build/test_project/old.nscn"); os.remove("build/test_project/old.ks") // since then
		editor.ed = editor.Editor{project_dir = "build/test_project", cam_zoom = 1}
		editor.scan_files()
		testing.expect(t, editor.left_open())
		ed := &editor.ed
		testing.expect_value(t, ed.scene_path, "level.nscn")
		testing.expect(t, len(ed.scene_tabs) == 2 && ed.scene_tabs[0] == "main.nscn" && ed.view3d)
		testing.expect(t, len(ed.docs) == 2 && ed.doc != nil && ed.doc.path == "a.ks" && ed.doc.cy == 2 && ed.tab == .Script)
		os.remove_all("build/test_project/.nuvia")
		close_project()
	})
}
