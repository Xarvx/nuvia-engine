package tests

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import "../src/editor"
import "../src/engine"
import ks "../src/kscript"

// What the editor does to a scene and to the files of a project. There is no window: nothing is drawn here.

@(private = "file")
SLIME :: "[Node2D] Slime\n    script = \"slime.ks\"\n    [Sprite2D] Body\n        modulate = \"#00ff00\"\n        [Label] Tag\n    [Label] Eye\n"
@(private = "file")
SLIME_KS :: "extends Node2D\n@export var speed: float = 1.5\n@export var steps = 3\n@export var title = \"x\"\n@export var friends: Array\n"
@(private = "file")
MAIN :: "[Node2D] Main\n    [slime.nscn] Slime1\n        position = Vec2(100, 50)\n        [Label] Extra\n    [ColorRect] Box\n        position = Vec2(10, 20)\n        [Label] Name\n    [Label] Last\n"

@(private = "file")
open_project :: proc(files: ..[2]string) {
	dir := project_with(..files)
	engine.g.edit_mode = true
	clear(&editor.sel_multi)
	editor.ed = editor.Editor{project_dir = dir, cam_zoom = 1}
	project, _ := engine.vfs_read_string("project.nuvia")
	engine.g.project = engine.parse_project(project)
	engine.g.on_report = editor.problem_heard
	editor.scan_files()
}

@(private = "file")
close_project :: proc() {
	engine.g.on_report = nil
	for len(engine.g.root.children) > 0 { engine.node_destroy(engine.g.root.children[0]) }
	engine.scenes_forget()
	editor.ed, editor.tr, editor.places = {}, {}, {}
}

@(private = "file") get  :: proc(path: string) -> ^engine.Node { return engine.node_get(editor.scene_root(), path) }
@(private = "file") now  :: proc() -> string { return engine.scene_to_string(editor.scene_root(), context.temp_allocator) }
@(private = "file") disk :: proc(path: string) -> string { data, _ := os.read_entire_file(fmt.tprintf("build/test_project/%s", path), context.temp_allocator); return string(data) }
@(private = "file") choose :: proc(paths: ..string) {
	clear(&editor.sel_multi)
	for p in paths { append(&editor.sel_multi, get(p)) }
	editor.ed.selected = get(paths[len(paths) - 1])
	if len(paths) == 1 { clear(&editor.sel_multi) }
}

@(test)
the_inspector_shows_every_property :: proc(t: ^testing.T) {
	NOT_SHOWN := [?]string{"locked", "autoplay", "anim_time", "points", "map", "map_offset", "animation_time"} // the lock of the tree, and what is drawn with the mouse
	for &p in engine.PROPS {
		if p.flags & {.Read, .Unsaved} != {} || p.type == .Signal { continue }
		left := p.kinds
		for s in editor.INSPECTOR { for r in s.rows { if r.prop == p.name { left -= s.kinds } } }
		known := false
		for name in NOT_SHOWN { known ||= name == p.name }
		testing.expectf(t, left == {} || known, "nobody can change '%s' of %v in the inspector", p.name, left)
	}
	for s in editor.INSPECTOR {
		for r in s.rows {
			if r.prop == "" { continue }
			found := false
			for kind in s.kinds { found ||= engine.find_prop(kind, r.prop) != nil }
			testing.expectf(t, found, "the inspector asks for '%s', which nothing has", r.prop)
		}
	}
}

@(test)
nodes_that_are_moved_stay_where_they_were :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		open_project({"main.nscn", "[Node2D] Main\n    [Node2D] A\n        position = Vec2(100, 50)\n        rotation = 90\n        scale = Vec2(2, 2)\n        [Label] In\n            position = Vec2(10, 0)\n    [Label] Out\n        position = Vec2(100, 70)\n    [Node3D] B\n        position = Vec3(1, 2, 3)\n        rotation = Vec3(0, 90, 0)\n        [Mesh3D] Cube\n            position = Vec3(0, 0, 1)\n"})
		testing.expect(t, editor.open_scene("main.nscn"))
		// into a node that is turned and twice as big, and out again
		testing.expect(t, editor.move_node(get("Out"), get("A")))
		n := get("A/Out")
		testing.expectf(t, n != nil && n.position == {10, 0} && n.rotation == -90 && n.scale == {0.5, 0.5}, "%v", now())
		testing.expect(t, editor.move_node(n, editor.scene_root()))
		testing.expectf(t, n.position == {100, 70} && n.rotation == 0 && n.scale == {1, 1}, "%v %v %v", n.position, n.rotation, n.scale)
		cube := get("B/Cube")
		was := engine.node_global_matrix3(cube)
		testing.expect(t, editor.move_node(cube, editor.scene_root()))
		is := engine.node_global_matrix3(cube)
		for i in 0 ..< 4 { for j in 0 ..< 4 { testing.expect(t, abs(was[i, j] - is[i, j]) < 1e-3) } }
		testing.expect_value(t, cube.pos3, engine.Vec3{2, 2, 3})
		// not into itself, nor the first node anywhere
		testing.expect(t, !editor.move_node(get("B"), get("B")) && !editor.move_node(editor.scene_root(), get("B")))
		close_project()
	})
}

@(test)
what_another_scene_brought_is_changed_there :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		open_project({"slime.nscn", SLIME}, {"slime.ks", SLIME_KS}, {"main.nscn", MAIN})
		testing.expect(t, editor.open_scene("main.nscn"))
		testing.expect_value(t, now(), MAIN)
		testing.expect_value(t, len(editor.ed.problems), 0)
		body := get("Slime1/Body")
		// it stays where it is, with its name
		testing.expect(t, !editor.rename_node(body, "Belly") && !editor.move_node(body, editor.scene_root()) && !editor.move_node(body, get("Slime1"), 1))
		testing.expect(t, strings.contains(editor.ed.status, "part of slime.nscn"))
		choose("Slime1/Body")
		editor.delete_selected()
		testing.expect_value(t, now(), MAIN)
		testing.expect(t, !editor.ed.changed)
		// what is made here goes after what the scene brought
		testing.expect(t, editor.move_node(get("Last"), get("Slime1"), 0))
		testing.expect_value(t, engine.node_get(get("Slime1"), "Last").parent.children[2].name, "Last")
		testing.expect_value(t, len(get("Slime1").children), 4)
		// a copy of one of its nodes is made here, and can be changed
		choose("Slime1/Body")
		editor.duplicate_selected()
		copy_ := editor.ed.selected
		testing.expect(t, copy_ != body && copy_.from == nil && copy_.name == "Body2" && copy_.parent == get("Slime1") && copy_.color == body.color)
		testing.expect(t, editor.rename_node(copy_, "Belly"))
		editor.commit_if_idle_now()
		// other values, yes: and they can be put back
		p := engine.find_prop(.Sprite2D, "modulate")
		choose("Slime1/Body")
		testing.expect(t, editor.put(body, p, "#ff0000", true))
		testing.expect(t, strings.contains(now(), "$Body.modulate = \"#ff0000\""))
		editor.put_back(body, p)
		testing.expect(t, !strings.contains(now(), "$Body"))
		// a scene does not go inside itself, by any way
		testing.expect(t, editor.add_scene("main.nscn") == nil && editor.add_scene("nothing.nscn") == nil)
		second := editor.add_scene("slime.nscn")
		testing.expect(t, second != nil && second.name == "Slime" && second.scene_path == "slime.nscn" && editor.ed.selected == second)
		third := editor.add_scene("slime.nscn")
		testing.expect(t, third != nil && third.name == "Slime2")
		editor.save_current()
		testing.expect(t, editor.open_scene("slime.nscn"))
		testing.expect(t, editor.add_scene("main.nscn") == nil && strings.contains(editor.ed.status, "already has that one inside"))
		// free of its scene, everything can be done with it
		testing.expect(t, editor.open_scene("main.nscn"))
		slime := get("Slime1")
		testing.expect(t, editor.detach_scene(slime) && slime.scene_path == "" && get("Slime1/Body").from == nil)
		testing.expect(t, !editor.rename_node(get("Slime1/Body"), "Belly") && editor.rename_node(get("Slime1/Body"), "Chest")) // the other one has that name
		testing.expect(t, strings.contains(now(), "    [Node2D] Slime1\n        script = \"slime.ks\"\n        position = Vec2(100, 50)\n        [Sprite2D] Chest\n"))
		close_project()
	})
}

@(test)
a_branch_that_becomes_a_scene :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		open_project({"main.nscn", MAIN}, {"slime.nscn", SLIME}, {"slime.ks", SLIME_KS})
		testing.expect(t, editor.open_scene("main.nscn"))
		testing.expect(t, !editor.save_as_scene(get("Box"), "", "main") && strings.contains(editor.ed.status, "already exists"))
		testing.expect(t, !editor.save_as_scene(editor.scene_root(), "", "all") && !editor.save_as_scene(get("Slime1/Body"), "", "body"))
		testing.expect(t, editor.save_as_scene(get("Box"), "parts", "box"))
		testing.expect_value(t, disk("parts/box.nscn"), "[ColorRect] Box\n    [Label] Name\n")
		box := get("Box")
		testing.expect(t, box.scene_path == "parts/box.nscn" && box.position == {10, 20} && editor.scene_root().children[1] == box && editor.ed.selected == box)
		testing.expect(t, strings.contains(now(), "    [parts/box.nscn] Box\n        position = Vec2(10, 20)\n    [Label] Last\n"))
		// and undone: the node is again made here
		editor.commit_if_idle_now()
		editor.do_undo()
		testing.expect_value(t, now(), MAIN)
		// a scene that starts as another one. With something to save, it asks before opening it
		get("Box").position.x += 1
		editor.mark_changed(); editor.commit_if_idle_now()
		testing.expect(t, editor.create_scene("", "enemies/big slime", "slime.nscn"))
		editor.do_later()
		testing.expect(t, editor.ed.scene_path == "main.nscn" && editor.mn.ask == .Unsaved && editor.mn.ask_path == "enemies/big slime.nscn")
		editor.do_undo()
		editor.request_open("enemies/big slime.nscn")
		editor.do_later()
		testing.expect_value(t, editor.ed.scene_path, "enemies/big slime.nscn")
		testing.expect_value(t, now(), "[slime.nscn] BigSlime\n")
		testing.expect(t, get("Body") != nil && get("Body").from == editor.scene_root())
		testing.expect(t, engine.scene_uses("enemies/big slime.nscn", "slime.nscn") && !engine.scene_uses("slime.nscn", "enemies/big slime.nscn"))
		testing.expect(t, editor.add_scene("slime.nscn") != nil)
		close_project()
	})
}

@(test)
undo_brings_back_what_was_chosen :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		open_project({"main.nscn", MAIN}, {"slime.nscn", SLIME}, {"slime.ks", SLIME_KS})
		testing.expect(t, editor.open_scene("main.nscn"))
		editor.ed.tree_folded[get("Box")] = true
		editor.ed.tree_folded[get("Slime1")] = false
		choose("Slime1", "Box")
		position := engine.find_prop(.Node2D, "position")
		editor.put_part(get("Box"), position, 0, 30) // the x of both, and each one keeps its y
		testing.expect(t, get("Box").position == {30, 20} && get("Slime1").position == {30, 50})
		editor.commit_if_idle_now()
		testing.expect(t, editor.ed.dirty && len(editor.ed.history.back) == 1)
		editor.do_undo()
		testing.expect_value(t, now(), MAIN)
		testing.expect(t, !editor.ed.dirty) // it is again what is on disk
		testing.expect(t, editor.ed.selected == get("Box") && len(editor.sel_multi) == 2 && editor.in_multi(get("Slime1")))
		testing.expect(t, editor.is_folded(get("Box")) && !editor.is_folded(get("Slime1")))
		editor.do_redo()
		testing.expect(t, editor.ed.dirty && get("Slime1").position == {30, 50} && editor.ed.selected == get("Box"))
		// what was chosen is no longer there: the nearest thing
		choose("Slime1")
		added := editor.add_scene("slime.nscn", get("Box"))
		testing.expect(t, added != nil && editor.ed.selected == added)
		editor.commit_if_idle_now()
		editor.do_undo()
		testing.expect(t, editor.ed.selected == get("Box/Name") || editor.ed.selected == get("Box"))
		editor.do_undo(); editor.do_undo(); editor.do_undo() // more than there are
		testing.expect_value(t, now(), MAIN)
		testing.expect(t, !editor.ed.dirty)
		close_project()
	})
}

@(test)
values_for_several_nodes_at_once :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		open_project({"main.nscn", "[Node2D] Main\n    [Label] A\n        font_size = 20\n    [Label] B\n        text = \"b\"\n    [Sprite2D] C\n"})
		testing.expect(t, editor.open_scene("main.nscn"))
		choose("B", "C", "A")
		a, b, c := get("A"), get("B"), get("C")
		z := engine.find_prop(.Label, "z_index")
		testing.expect(t, editor.put(a, z, i64(4)))
		testing.expect(t, a.z_index == 4 && b.z_index == 4 && c.z_index == 4)
		size := engine.find_prop(.Label, "font_size") // only the two that are a text
		testing.expect(t, editor.put(a, size, i64(100000)))
		testing.expect(t, a.font_size == b.font_size && a.font_size < 100000)
		editor.put_back(a, size)
		testing.expect_value(t, a.font_size, engine.default_node(.Label).font_size)
		color := engine.find_prop(.Label, "color")
		testing.expect(t, !editor.put(a, color, "red-ish") && editor.ed.status != "")
		testing.expect(t, editor.put(a, color, "#ff0000") && b.color == {1, 0, 0, 1})
		editor.give_file(c, "texture", "nothing.png")
		testing.expect(t, c.texture == nil && strings.contains(editor.ed.status, "there is no file nothing.png"))
		close_project()
	})
}

@(test)
rows_that_are_dropped :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		open_project({"main.nscn", "[Node] Main\n    [Node] A\n    [Node] B\n    [Node] C\n    [Node] D\n        [Node] A\n"})
		testing.expect(t, editor.open_scene("main.nscn"))
		order :: proc(n: ^engine.Node) -> string {
			sb := strings.builder_make(context.temp_allocator)
			for c in n.children { strings.write_string(&sb, c.name); strings.write_byte(&sb, ' ') }
			return strings.to_string(sb)
		}
		root := editor.scene_root()
		choose("A")
		editor.perform_drop(get("A"), get("C"), .After)
		testing.expect_value(t, order(root), "B C A D ")
		editor.perform_drop(get("D"), get("B"), .Before)
		testing.expect_value(t, order(root), "D B C A ")
		choose("B", "C") // both, in their order
		editor.perform_drop(get("B"), get("D"), .Before)
		testing.expect_value(t, order(root), "B C D A ")
		editor.perform_drop(get("B"), get("A"), .After)
		testing.expect_value(t, order(root), "D A B C ")
		choose("A")
		editor.perform_drop(get("A"), get("D"), .Inside) // there is an A in it
		testing.expect_value(t, order(get("D")), "A A2 ")
		editor.perform_drop(get("D"), get("D/A"), .Inside) // inside itself: no
		testing.expect_value(t, order(root), "D B C ")
		choose("C"); editor.reorder_selected(-1)
		testing.expect_value(t, order(root), "D C B ")
		editor.reorder_selected(-1); editor.reorder_selected(-1)
		testing.expect_value(t, order(root), "C D B ")
		choose("B"); editor.indent_selected()
		testing.expect(t, order(root) == "C D " && order(get("D")) == "A A2 B ")
		editor.outdent_selected()
		testing.expect_value(t, order(root), "C D B ")
		testing.expect(t, !editor.rename_node(get("B"), "D") && !editor.rename_node(get("B"), "a/b") && !editor.rename_node(get("B"), "  "))
		testing.expect(t, editor.rename_node(get("B"), "  Bee ") && get("Bee") != nil)
		editor.delete_selected()
		testing.expect_value(t, order(root), "C D ")
		editor.delete_selected() // the root stays
		testing.expect(t, editor.scene_root() == root)
		close_project()
	})
}

@(test)
names_and_order_of_files :: proc(t: ^testing.T) {
	for good in ([]string{"a", "level 2.nscn", "ñandú.png", "com10", "console", "a.b.c"}) { testing.expect(t, editor.name_works(good), good) }
	for bad in ([]string{"", ".", "..", ".hidden", "a.", "a ", "a/b", "a\\b", "a:b", "what?", "con", "NUL.txt", "Com3.ks", "tab\t"}) { testing.expect(t, !editor.name_works(bad), bad) }
	sorted := []string{"a/z.ks", "art/b/c.png", "art/a.png", "Bee.ks", "chapter/", "a1.ks", "level2.nscn", "level10.nscn", "level10b.nscn", "Main.nscn"}
	for x, i in sorted { for y, j in sorted { if i != 4 && j != 4 && i != 3 && j != 3 && i != 5 && j != 5 { testing.expectf(t, editor.path_less(x, y) == (i < j), "%s < %s", x, y) } } }
	testing.expect(t, editor.path_less("a1.ks", "Bee.ks") && !editor.path_less("Bee.ks", "a1.ks") && !editor.path_less("x", "x"))
}

@(test)
a_file_with_another_name :: proc(t: ^testing.T) {
	KS :: "extends Node2D\nvar a = \"art/coin.png\"\nvar b = 'art/coin.png' # art/coin.png\nvar c = \"art/\" + a\nvar d = \"xart/coin.png\"\nvar e = \"art\"\n"
	{
		text, count := editor.path_renamed(KS, "art/coin.png", "gold.png", false, .Script)
		testing.expect_value(t, count, 2)
		testing.expect_value(t, text, "extends Node2D\nvar a = \"gold.png\"\nvar b = 'gold.png' # art/coin.png\nvar c = \"art/\" + a\nvar d = \"xart/coin.png\"\nvar e = \"art\"\n")
		text, count = editor.path_renamed(KS, "art", "pictures", true, .Script)
		testing.expect_value(t, count, 3)
		testing.expect(t, strings.contains(text, "'pictures/coin.png' # art/") && strings.contains(text, "\"pictures/\" + a") && strings.contains(text, "e = \"art\""))
		text, count = editor.path_renamed("main_scene = a.nscn\ntranslations = \"a.nlf, lang/b.nlf\"\nx = lang/b.nlf, a.nscn\n", "a.nscn", "b.nscn", false, .Other)
		testing.expect(t, count == 2 && text == "main_scene = b.nscn\ntranslations = \"a.nlf, lang/b.nlf\"\nx = lang/b.nlf, b.nscn\n")
	}
	with_game(t, proc(t: ^testing.T) {
		open_project({"project.nuvia", "name = \"T\"\nmain_scene = \"main.nscn\"\n"}, {"main.nscn", MAIN}, {"slime.nscn", SLIME}, {"slime.ks", SLIME_KS}, {"notes.ks", "var s = \"slime.nscn\"\n"}, {"art/logo.png", "p"}, {"art/logo.es.png", "e"})
		testing.expect(t, editor.open_scene("main.nscn"))
		testing.expect_value(t, len(editor.ed.files), 7)
		testing.expect(t, editor.file_there("art/logo.es.png") && !editor.file_there("art/logo.fr.png"))
		testing.expect_value(t, editor.path_uses("slime.nscn", false), 2)
		editor.open_script("notes.ks")
		testing.expect(t, editor.move_path("slime.nscn", "enemies/slime.nscn"))
		testing.expect(t, strings.contains(disk("main.nscn"), "[enemies/slime.nscn] Slime1") && disk("notes.ks") == "var s = \"enemies/slime.nscn\"\n")
		testing.expect(t, editor.doc_text(editor.ed.doc) == "var s = \"enemies/slime.nscn\"\n" && !editor.ed.doc.dirty)
		testing.expect(t, get("Slime1").scene_path == "enemies/slime.nscn" && get("Slime1/Body") != nil && !editor.ed.dirty)
		testing.expect(t, editor.rename_path("enemies", "monsters"))
		testing.expect_value(t, get("Slime1").scene_path, "monsters/slime.nscn")
		// the open scene, which is also the first of the game; with its ending if nobody writes it
		testing.expect(t, editor.rename_path("main.nscn", "garden"))
		testing.expect(t, editor.ed.scene_path == "garden.nscn" && engine.g.project.main_scene == "garden.nscn" && strings.contains(disk("project.nuvia"), "garden.nscn"))
		testing.expect(t, editor.save_current() && !os.exists("build/test_project/main.nscn"))
		// the versions for each language go with it
		testing.expect(t, editor.rename_path("art/logo.png", "title.png"))
		testing.expect(t, editor.file_there("art/title.png") && editor.file_there("art/title.es.png") && !editor.file_there("art/logo.es.png"))
		testing.expect(t, !editor.rename_path("garden.nscn", "a/b") && !editor.rename_path("notes.ks", "slime.ks") && !editor.move_path("art", "art/inside"))
		_, made := editor.make_script("", "slime")
		testing.expect(t, !made && !editor.make_folder("", "nul") && editor.make_folder("", "new/deep"))
		close_project()
	})
}

@(test)
what_changes_outside_the_editor :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		open_project({"main.nscn", MAIN}, {"slime.nscn", SLIME}, {"slime.ks", SLIME_KS})
		testing.expect(t, editor.open_scene("main.nscn"))
		write :: proc(path, text: string) { _ = os.write_entire_file(fmt.tprintf("build/test_project/%s", path), transmute([]u8)text) }
		look :: proc() { editor.scripts_look(); editor.scenes_look() }
		look()
		testing.expect_value(t, len(editor.ed.history.back), 0)
		// a scene that is inside this one, with a change here that is not saved
		choose("Slime1/Eye")
		get("Slime1").position = {7, 7}
		editor.mark_changed()
		slime, _ := strings.replace_all(SLIME, "#00ff00", "#0000ff", context.temp_allocator)
		write("slime.nscn", slime)
		look()
		testing.expect(t, get("Slime1").position == {7, 7} && get("Slime1/Body").color == {0, 0, 1, 1} && editor.ed.dirty && editor.ed.selected == get("Slime1/Eye"))
		// this one: what is not saved is not lost
		write("main.nscn", "[Node2D] Other\n")
		look()
		testing.expect(t, editor.scene_root().name == "Main" && strings.contains(editor.ed.status, "also changed outside"))
		editor.save_current()
		write("main.nscn", "[Node2D] Other\n    [Label] New\n")
		look()
		testing.expect(t, editor.scene_root().name == "Other" && get("New") != nil && !editor.ed.dirty)
		editor.do_undo() // it is one more step
		testing.expect(t, editor.scene_root().name == "Main" && editor.ed.dirty)
		// a script
		editor.open_script("slime.ks")
		d := editor.ed.doc
		script := engine.g.interp.scripts["slime.ks"]
		_, exported := ks.export_type(script, "speed")
		testing.expect(t, exported)
		write("slime.ks", "extends Node2D\n@export var jump = 2\n")
		look()
		testing.expect_value(t, editor.doc_text(d), "extends Node2D\n@export var jump = 2\n")
		_, exported = ks.export_type(engine.g.interp.scripts["slime.ks"], "jump")
		testing.expect(t, exported)
		editor.doc_insert(d, "# mine\n")
		d.dirty = true
		write("slime.ks", "extends Node\n")
		look()
		testing.expect(t, strings.has_prefix(editor.doc_text(d), "# mine") && strings.contains(editor.ed.status, "also changed outside"))
		close_project()
	})
}

@(test)
what_a_dropped_file_does :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		PNG :: "\x89PNG" // the editor only has to know where it goes
		open_project({"main.nscn", "[Node2D] Main\n    [Sprite2D] Hero\n        position = Vec2(50, 60)\n    [Node2D] Empty\n"}, {"slime.nscn", SLIME}, {"slime.ks", SLIME_KS}, {"art/coin.png", PNG}, {"art/tree.glb", "x"}, {"font.ttf", "x"}, {"hit.wav", "x"}, {"notes.txt", "x"})
		testing.expect(t, editor.open_scene("main.nscn"))
		ed := &editor.ed
		ed.tree_body, ed.viewport, ed.files_body, editor.insp_body = {0, 0, 200, 300}, {200, 0, 400, 400}, {0, 300, 200, 300}, {600, 0, 200, 400}
		ed.cam_pos, ed.cam_zoom, ed.snap_idx = {0, 0}, 1, 0
		rows :: proc() {
			clear(&editor.ed.tree_rects_prev)
			y: i32
			add :: proc(n: ^engine.Node, y: ^i32) { append(&editor.ed.tree_rects_prev, editor.Tree_Rect{n, {0, y^, 200, 20}}); y^ += 20; for c in n.children { add(c, y) } }
			add(editor.scene_root(), &y)
		}
		rows() // Main 0, Hero 20, Empty 40
		plan := editor.drop_plan("slime.nscn", 50, 50) // in the middle of Empty
		testing.expect(t, plan.act == .Add && plan.node == get("Empty") && plan.where_ == .Inside)
		editor.plan_do(plan)
		testing.expect(t, get("Empty/Slime") != nil && ed.selected == get("Empty/Slime"))
		rows()
		editor.plan_do(editor.drop_plan("slime.nscn", 50, 21)) // on the upper edge of Hero
		testing.expect_value(t, editor.scene_root().children[0].name, "Slime")
		rows()
		editor.plan_do(editor.drop_plan("slime.nscn", 50, 290)) // below them all
		testing.expect(t, get("Slime2") != nil && editor.scene_root().children[3] == get("Slime2"))
		// the picture and the script of a node
		rows()
		hero: i32
		for row in ed.tree_rects_prev { if row.node == get("Hero") { hero = row.r.y } }
		plan = editor.drop_plan("art/coin.png", 50, hero + 10)
		testing.expect(t, plan.act == .Give && plan.prop == "texture" && plan.node == get("Hero"))
		editor.plan_do(editor.drop_plan("slime.ks", 50, hero + 1))
		testing.expect_value(t, get("Hero").script_path, "slime.ks")
		// on the view, in its place
		plan = editor.drop_plan("slime.nscn", 400 + 30, 200 - 40)
		testing.expect(t, plan.act == .Add && plan.placed)
		editor.plan_do(plan)
		testing.expect_value(t, ed.selected.position, engine.Vec2{30, -40})
		plan = editor.drop_plan("art/coin.png", 400 + 50, 200 + 60)
		testing.expect(t, plan.act == .Add && plan.kind == .Sprite2D)
		testing.expect(t, editor.drop_plan("art/tree.glb", 400, 200).why != "" && editor.drop_plan("hit.wav", 400, 200).why != "" && editor.drop_plan("notes.txt", 400, 200).act == .None)
		// the inspector: what is chosen
		ed.selected = get("Empty")
		testing.expect(t, editor.drop_plan("art/coin.png", 700, 100).why != "")
		plan = editor.drop_plan("slime.ks", 700, 100)
		testing.expect(t, plan.act == .Give && plan.prop == "script" && plan.node == get("Empty"))
		// another folder
		append(&ed.file_rects_prev, editor.File_Rect{{0, 300, 200, 20}, "art", "art"}, editor.File_Rect{{0, 320, 200, 20}, "", "font.ttf"})
		testing.expect(t, editor.drop_plan("notes.txt", 50, 330).act == .None)
		plan = editor.drop_plan("notes.txt", 50, 305)
		testing.expect(t, plan.act == .Move && plan.prop == "art")
		editor.plan_do(plan)
		testing.expect(t, editor.file_there("art/notes.txt") && !editor.file_there("notes.txt"))
		// a scene does not go inside itself
		plan = editor.drop_plan("main.nscn", 400, 200)
		testing.expect(t, plan.act == .None && plan.why != "")
		close_project()
	})
}

@(test)
a_click_goes_into_a_scene_little_by_little :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		open_project({"flower.nscn", "[Node2D] Flower\n    [ColorRect] Petals\n        [ColorRect] Heart\n"}, {"bed.nscn", "[Node2D] Bed\n    [flower.nscn] Left\n    [flower.nscn] Right\n"}, {"main.nscn", "[Node2D] Main\n    [bed.nscn] Bed\n    [ColorRect] Box\n"})
		testing.expect(t, editor.open_scene("main.nscn"))
		ed := &editor.ed
		heart, left, bed := get("Bed/Left/Petals/Heart"), get("Bed/Left"), get("Bed")
		click :: proc(n: ^engine.Node, twice := false) -> ^engine.Node { editor.ed.selected = editor.pick_level(n, twice); return editor.ed.selected }
		testing.expect(t, click(heart) == bed && click(heart) == bed)
		testing.expect(t, click(heart, true) == left && click(heart) == left)
		testing.expect(t, click(get("Bed/Right/Petals")) == get("Bed/Right")) // the same depth
		testing.expect(t, click(heart) == left && click(heart, true) == heart && click(heart, true) == heart)
		testing.expect(t, click(get("Bed/Left/Petals")) == get("Bed/Left/Petals")) // its brother in the same flower
		testing.expect(t, click(get("Box")) == get("Box") && click(heart) == bed)
		testing.expect(t, click(nil) == nil)
		// what is hidden, or in a scene that is locked, is not there for a click
		get("Bed/Left/Petals").size = {40, 40}
		hit :: proc() -> ^engine.Node { n: ^engine.Node; z := min(int); editor.pick(editor.scene_root(), {30, 30}, &n, &z); return n }
		get("Box").size, get("Bed/Right/Petals").size, heart.size = {1, 1}, {1, 1}, {1, 1}
		get("Bed/Right/Petals/Heart").size = {1, 1}
		testing.expect(t, hit() == get("Bed/Left/Petals"))
		left.visible = false
		testing.expect(t, hit() == nil)
		left.visible = true
		bed.locked = true
		testing.expect(t, hit() == nil)
		close_project()
	})
}

@(test)
the_texts_of_scenes_inside_scenes :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		open_project(
			{"button.nscn", "[TouchButton] Button\n    text = \"ok\"\n    font_size = 30\n"},
			{"menu.nscn", "[Node2D] Menu\n    [button.nscn] Yes\n    [button.nscn] No\n        text = \"no\"\n    [Label] Title\n        size = Vec2(200, 0)\n        text = \"title \\\"x\\\"\"\n    [Label] Version\n        text = \"v1\"\n        translate = false\n"},
			{"main.nscn", "[Node2D] Main\n    [menu.nscn] Menu\n        $Title.text = \"hello\"\n        $No.position = Vec2(1, 1)\n        $Version.text = \"v2\"\n"},
			{"hud.ks", "extends Node\nfunc f():\n    print(tr(\"from a script\")) # tr(\"nothing\")\n"})
		used :: proc(key: string) -> string {
			sb := strings.builder_make(context.temp_allocator)
			for u in editor.texts_used_in(key) { fmt.sbprintf(&sb, "%s\n", editor.use_label(u)) }
			return strings.to_string(sb)
		}
		testing.expect_value(t, used("ok"), "button.nscn\n") // its copies say something else, or the same: they are not counted again
		testing.expect_value(t, used("no"), "menu.nscn  No\n")
		testing.expect_value(t, used("title \"x\""), "menu.nscn  Title\n")
		testing.expect_value(t, used("hello"), "main.nscn  Menu/Title\n")
		testing.expect(t, used("v1") == "" && used("v2") == "" && used("nothing") == "") // it says that it is not translated; it is a comment
		testing.expect_value(t, used("from a script"), "hud.ks:3\n")
		// the open scene counts as it is here, saved or not
		testing.expect(t, editor.open_scene("menu.nscn"))
		engine.set_text(&get("Title").text, "from a script")
		editor.mark_changed()
		editor.commit_if_idle_now()
		testing.expect_value(t, used("from a script"), "hud.ks:3\nmenu.nscn  Title\n")
		testing.expect_value(t, used("title \"x\""), "")
		close_project()
	})
}

@(test)
undo_and_what_is_on_disk :: proc(t: ^testing.T) {
	@(static) put: string // what `history_go` made
	take :: proc(text: string) -> bool { put = strings.clone(text, context.temp_allocator); return true }
	h: editor.History
	editor.history_start(&h, "one")
	testing.expect(t, !editor.history_dirty(&h) && !editor.history_go(&h, false, take) && !editor.history_step(&h, "one"))
	for text in ([]string{"one two", "one 2", "", "ñandú"}) { testing.expect(t, editor.history_step(&h, text)) }
	editor.history_saved(&h)
	for text in ([]string{"", "one 2", "one two", "one"}) { testing.expect(t, editor.history_go(&h, false, take) && put == text && h.now == text && editor.history_dirty(&h)) }
	for text in ([]string{"one two", "one 2", "", "ñandú"}) { testing.expect(t, editor.history_go(&h, true, take) && put == text) }
	testing.expect(t, !editor.history_dirty(&h) && !editor.history_go(&h, true, take)) // it is as it was saved
	testing.expect(t, !editor.history_go(&h, false, proc(text: string) -> bool { return false }) && h.now == "ñandú") // it could not be made again
	testing.expect(t, editor.history_go(&h, false, take) && editor.history_step(&h, "else") && !editor.history_go(&h, true, take)) // what had been undone is no longer there
	for i in 0 ..< 700 { editor.history_step(&h, fmt.tprintf("%d", i)) }
	testing.expect(t, len(h.back) == 500 && h.size < 5000)
	editor.history_start(&h, "")
	testing.expect(t, h.size == 0 && len(h.back) == 0 && !editor.history_dirty(&h))
}

@(private = "file")
TEXTS :: "nlf = 1\nlanguages = en, es\n\n[start]\nen = Start\nes = Empezar\n\n[coins]\nen.one = {n} coin\nen.other = {n} coins\n\n[quit]\nnote = To the desktop\nen = Quit\nes = Salir\n"

@(test)
the_table_of_the_texts :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		open_project({"project.nuvia", "name = x\ntranslations = lang/game.nlf\n"}, {"lang/another.nlf", "nlf = 1\nlanguages = en\n"}, {"lang/game.nlf", TEXTS}, {"main.nscn", MAIN})
		ed, tr := &editor.ed, &editor.tr
		go :: proc(key, form, lang: string) { editor.texts_choose({key, form, lang}, false); editor.texts_choose_now() }
		at :: proc() -> string { if editor.tr.moving { editor.texts_choose_now() }; return fmt.tprintf("%s.%s.%s", editor.tr.at.key, editor.tr.at.form, editor.tr.at.lang) }
		says :: proc(key, form, lang: string) -> string { return engine.nlf_get(engine.nlf_find(editor.tr.table, key), lang, form) }
		testing.expect(t, editor.open_scene("main.nscn"))
		testing.expect(t, editor.texts_ready() && tr.path == "lang/game.nlf" && editor.texts_used()) // the one that the game loads goes first
		testing.expect(t, len(editor.texts_files()) == 2 && !editor.texts_files()[1].used)
		testing.expect(t, len(editor.texts_rows()) == 4 && tr.missing[0] == 0 && tr.missing[1] == 2) // a plural has two forms in both languages

		// what is written, and back
		go("coins", "one", "es")
		editor.texts_write(tr.at, "{n} moneda")
		testing.expect(t, editor.texts_dirty() && says("coins", "one", "es") == "{n} moneda")
		editor.texts_rows()
		testing.expect_value(t, tr.missing[1], 1)
		editor.texts_next_missing("es", false)
		testing.expect_value(t, at(), "coins.other.es")
		ed.tab = .Text
		editor.do_undo()
		testing.expect(t, !editor.texts_dirty() && says("coins", "one", "es") == "" && at() == "coins.one.es") // it goes to what has changed
		editor.do_redo()
		testing.expect(t, editor.texts_dirty() && says("coins", "one", "es") == "{n} moneda")

		// the scene and the texts have one undo: the last thing first
		choose("Box")
		position := engine.find_prop(.Node2D, "position")
		editor.put_part(get("Box"), position, 0, 30)
		editor.commit_if_idle_now()
		editor.texts_note(engine.nlf_find(tr.table, "start"), "a button")
		editor.do_undo()
		testing.expect(t, engine.nlf_find(tr.table, "start").note == "" && get("Box").position.x == 30)
		editor.do_undo()
		testing.expect(t, get("Box").position.x == 10 && says("coins", "one", "es") == "{n} moneda")
		editor.do_undo()
		testing.expect(t, says("coins", "one", "es") == "" && !editor.can_undo())
		for _ in 0 ..< 3 { editor.do_redo() }
		testing.expect(t, engine.nlf_find(tr.table, "start").note == "a button" && get("Box").position.x == 30 && !editor.can_redo())
		ed.tab = .Scene // away from the texts it is only for the scene
		editor.do_undo()
		testing.expect(t, get("Box").position.x == 10 && engine.nlf_find(tr.table, "start").note == "a button")

		// names
		testing.expect(t, !editor.texts_add("quit") && !editor.texts_add("  ") && len(tr.table.entries) == 3)
		go("start", "", "es")
		testing.expect(t, editor.texts_add("two\\nlines") && at() == "two\nlines..en" && tr.table.entries[1].key == "two\nlines") // after the chosen one
		editor.texts_rename(engine.nlf_find(tr.table, "two\nlines"), "start")
		editor.texts_rename(engine.nlf_find(tr.table, "two\nlines"), "options")
		testing.expect(t, tr.at.key == "options" && len(tr.table.entries) == 4 && says("start", "", "en") == "Start")
		editor.texts_rows()
		editor.texts_remove("options")
		testing.expect(t, at() == "coins.one.en" && len(tr.table.entries) == 3) // what is now in its place

		// languages
		testing.expect(t, !editor.texts_add_language("español") && !editor.texts_add_language("ES") && editor.texts_add_language("pt_br") && at() == "coins.one.pt-BR")
		editor.texts_remove_language("en")
		testing.expect(t, len(tr.table.languages) == 2 && says("quit", "", "en") == "")
		ed.tab = .Text
		editor.do_undo()
		testing.expect(t, len(tr.table.languages) == 3 && says("quit", "", "en") == "Quit")
		editor.texts_move_language("pt-BR", 5) // there is no such place
		editor.texts_move_language("es", -1)
		testing.expect(t, tr.table.languages[0] == "es" && tr.table.languages[1] == "en")

		// what another program writes
		write :: proc(path, text: string) { _ = os.write_entire_file(fmt.tprintf("build/test_project/%s", path), transmute([]u8)text); editor.tr.stamp = 1 }
		write("lang/game.nlf", "nlf = 1\nlanguages = en\n\n[outside]\nen = Outside\n")
		editor.texts_look()
		testing.expect(t, editor.texts_dirty() && len(tr.table.entries) == 3 && strings.contains(ed.status, "has also changed outside")) // what is not saved here is not lost
		testing.expect(t, editor.texts_save() && !editor.texts_dirty())
		write("lang/game.nlf", "nlf = 1\nlanguages = en\n\n[outside]\nen = Outside\n")
		editor.texts_look()
		testing.expect(t, len(tr.table.entries) == 1 && !editor.texts_dirty() && at() == "outside..en")
		editor.do_undo()
		testing.expect(t, len(tr.table.entries) == 3 && editor.texts_dirty())

		// another file: the one there was is saved
		testing.expect(t, editor.texts_open("lang/another.nlf") && !editor.texts_used() && len(editor.texts_rows()) == 0)
		testing.expect(t, strings.contains(disk("lang/game.nlf"), "Empezar"))
		editor.texts_add_to_game("lang/another.nlf")
		testing.expect(t, editor.texts_used() && strings.contains(disk("project.nuvia"), "translations = \"lang/game.nlf, lang/another.nlf\""))
		_ = os.remove("build/test_project/lang/another.nlf")
		editor.scan_files()
		testing.expect(t, editor.texts_ready() && tr.path == "lang/game.nlf") // it is no longer there
		close_project()
	})
}
