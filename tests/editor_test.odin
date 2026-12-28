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

open_project :: proc(files: ..[2]string) {
	dir := project_with(..files)
	engine.g.edit_mode = true
	clear(&editor.sel_multi)
	editor.ed = editor.Editor{project_dir = dir, cam_zoom = 1}
	editor.ed.ui.ctx.frame = 1 // as if something had been drawn
	project, _ := engine.vfs_read_string("project.nuvia")
	engine.g.project = engine.parse_project(project)
	engine.g.on_report = editor.problem_heard
	editor.scan_files()
}

close_project :: proc() {
	engine.g.on_report = nil
	for len(engine.g.root.children) > 0 { engine.node_destroy(engine.g.root.children[0]) }
	engine.scenes_forget()
	editor.search_close(back = false)
	editor.ed, editor.tr, editor.places, editor.dbg = {}, {}, {}, {}
	editor.sr, editor.inside, editor.np = {}, {}, {}
	editor.mn, editor.rn = {}, {}
	editor.grip = {}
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
		SETTINGS :: "# lang/a.nlf\nname = \"lang\"\r\ntranslations = \"lang/a.nlf, my a.nlf, lang/b.nlf\"\r\nexport_skip = \"/lang, *.psd, art/lang, lang/a.nlf\"\nfont.es=lang/a.nlf"
		text, count = editor.path_renamed(SETTINGS, "lang/a.nlf", "x.nlf", false, .Other)
		testing.expect_value(t, count, 3)
		testing.expect_value(t, text, "# lang/a.nlf\nname = \"lang\"\r\ntranslations = \"x.nlf, my a.nlf, lang/b.nlf\"\r\nexport_skip = \"/lang, *.psd, art/lang, x.nlf\"\nfont.es=x.nlf")
		text, count = editor.path_renamed(SETTINGS, "lang", "texts", true, .Other)
		testing.expect_value(t, count, 5)
		testing.expect_value(t, text, "# lang/a.nlf\nname = \"lang\"\r\ntranslations = \"texts/a.nlf, my a.nlf, texts/b.nlf\"\r\nexport_skip = \"/texts, *.psd, art/lang, texts/a.nlf\"\nfont.es=texts/a.nlf")
		text, count = editor.path_renamed(SETTINGS, "a.nlf", "x.nlf", false, .Other)
		testing.expect(t, count == 0 && text == SETTINGS)
	}
	with_game(t, proc(t: ^testing.T) {
		open_project({"project.nuvia", "name = \"T\"\nmain_scene = \"main.nscn\"\n"}, {"main.nscn", MAIN}, {"slime.nscn", SLIME}, {"slime.ks", SLIME_KS}, {"notes.ks", "var s = \"slime.nscn\"\n"}, {"art/logo.png", "p"}, {"art/logo.es.png", "e"})
		testing.expect(t, editor.open_scene("main.nscn"))
		testing.expect_value(t, len(editor.ed.files), 7)
		testing.expect(t, editor.file_there("art/logo.es.png") && !editor.file_there("art/logo.fr.png"))
		uses := editor.path_used("slime.nscn")
		if testing.expect_value(t, len(uses), 2) {
			testing.expect(t, uses[0].file == "main.nscn" && uses[0].line == 2 && uses[0].text == "[slime.nscn] Slime1")
			testing.expect(t, uses[1].file == "notes.ks" && uses[1].line == 1 && uses[1].text == "var s = \"slime.nscn\"")
		}
		editor.open_script("notes.ks")
		testing.expect(t, editor.move_path("slime.nscn", "enemies/slime.nscn"))
		testing.expect(t, strings.contains(disk("main.nscn"), "[enemies/slime.nscn] Slime1") && disk("notes.ks") == "var s = \"enemies/slime.nscn\"\n")
		testing.expect(t, editor.doc_text(editor.ed.doc) == "var s = \"enemies/slime.nscn\"\n" && !editor.doc_dirty(editor.ed.doc))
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

// The files that a model names go with it, but for those that another one needs.
@(test)
a_model_goes_with_what_it_needs :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		OBJ :: "mtllib %s\nv 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n"
		open_project({"main.nscn", "[Node3D] Main\n    [Mesh3D] House\n        model = \"house.obj\"\n    [Sprite2D] Wall\n        texture = \"skins/red wall.png\"\n"},
			{"house.obj", fmt.tprintf(OBJ, "mats/house.mtl")}, {"mats/house.mtl", "newmtl a\nmap_Kd -s 1 1 1 ../skins/red wall.png\nnewmtl b\nmap_Kd door.png\n"}, {"mats/door.png", "x"}, {"skins/red wall.png", "x"},
			{"tree.gltf", "{\"buffers\":[{\"uri\":\"tree%20one.bin\",\"byteLength\":1},{\"uri\":\"data:application/octet-stream;base64,AAAA\"}],\"images\":[{\"uri\":\"leaf.png\"},{\"uri\":\"C:/art/not here.png\"}]}"},
			{"tree one.bin", "x"}, {"leaf.png", "x"}, {"bush.gltf", "{\"images\":[{\"uri\":\"leaf.png\"}]}"})
		testing.expect(t, editor.open_scene("main.nscn"))
		names :: proc(uses: []editor.Use) -> string {
			sb := strings.builder_make(context.temp_allocator)
			for u in uses { fmt.sbprintf(&sb, "%s:%d ", u.file, u.line) }
			return strings.to_string(sb)
		}
		testing.expect_value(t, names(editor.path_used("house.obj")), "main.nscn:3 ")
		testing.expect_value(t, names(editor.path_used("mats/house.mtl")), "house.obj:0 ")
		testing.expect_value(t, names(editor.path_used("skins/red wall.png")), "mats/house.mtl:0 main.nscn:5 ")
		testing.expect_value(t, names(editor.path_used("leaf.png")), "bush.gltf:0 tree.gltf:0 ")
		testing.expect_value(t, names(editor.path_used("mats", true)), "house.obj:0 ")
		what_it_said()

		testing.expect(t, editor.move_path("house.obj", "models/house.obj"))
		for f in ([]string{"models/house.obj", "models/mats/house.mtl", "models/mats/door.png", "models/skins/red wall.png"}) { testing.expect(t, editor.file_there(f), f) }
		testing.expect_value(t, len(editor.ed.files), 9)
		testing.expect(t, strings.contains(disk("main.nscn"), "\"models/house.obj\"") && strings.contains(disk("main.nscn"), "\"models/skins/red wall.png\""))
		testing.expect(t, strings.contains(editor.ed.status, "2 places"), editor.ed.status)
		// only what no other one needs, and it says who does not find something
		testing.expect(t, editor.move_path("tree.gltf", "models/tree.gltf"))
		testing.expect(t, editor.file_there("models/tree one.bin") && editor.file_there("leaf.png") && !editor.file_there("models/leaf.png"))
		testing.expect(t, strings.contains(editor.ed.status, "but models/tree.gltf does not find"), editor.ed.status)
		testing.expect(t, editor.move_path("leaf.png", "models/leaf.png"))
		testing.expect(t, strings.contains(editor.ed.status, "but bush.gltf does not find"), editor.ed.status)
		// with a folder goes all it has; another name in the same folder takes nothing
		testing.expect(t, editor.move_path("models", "art/3d") && editor.file_there("art/3d/skins/red wall.png") && !strings.contains(editor.ed.status, "does not find"), editor.ed.status)
		testing.expect(t, editor.rename_path("art/3d/house.obj", "home") && editor.file_there("art/3d/home.obj") && editor.file_there("art/3d/mats/house.mtl"))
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
		ed.cam_pos, ed.cam_zoom, editor.prefs.grid = {0, 0}, 1, 0
		ed.tree_list.at, ed.files_list.at = {0, 0, 200, 20}, {0, 300, 200, 20}
		editor.tree_show("") // Main 0, Hero 20, Empty 40
		plan := editor.drop_plan("slime.nscn", 50, 50) // in the middle of Empty
		testing.expect(t, plan.act == .Add && plan.node == get("Empty") && plan.where_ == .Inside)
		editor.plan_do(plan)
		testing.expect(t, get("Empty/Slime") != nil && ed.selected == get("Empty/Slime"))
		editor.tree_show("")
		editor.plan_do(editor.drop_plan("slime.nscn", 50, 21)) // on the upper edge of Hero
		testing.expect_value(t, editor.scene_root().children[0].name, "Slime")
		editor.tree_show("")
		editor.plan_do(editor.drop_plan("slime.nscn", 50, 290)) // below them all
		testing.expect(t, get("Slime2") != nil && editor.scene_root().children[3] == get("Slime2"))
		// the picture and the script of a node
		editor.tree_show("")
		hero: i32
		for row, i in ed.tree_rows { if row.node == get("Hero") { hero = i32(i) * 20 } }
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
		// another folder: the row of art, and then those of what it has
		testing.expect(t, editor.drop_plan("notes.txt", 50, 300 + 3 * 20).act == .None)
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

@(test)
the_best_name_is_the_first :: proc(t: ^testing.T) {
	better :: proc(t: ^testing.T, q, a, b: string) {
		x, y := editor.fuzzy(q, a), editor.fuzzy(q, b)
		testing.expectf(t, x > y && y >= 0, "%q: %q has %d and %q has %d", q, a, x, b, y)
	}
	better(t, "player", "player.ks", "player/of/the/door.ks") // the name of a file counts more than its folder
	better(t, "main", "main.ks", "domain.ks") // the beginning of a word, more than its middle
	better(t, "pb", "PlayerBody", "superb")
	better(t, "door", "door.ks", "door_of_the_castle.ks") // the shortest
	better(t, "coin", "a_corner/coin.ks", "c/o/i/n.ks") // all together, though they begin after other ones that would do
	better(t, "cámara", "Camara", "CamaraDos")
	testing.expect(t, editor.fuzzy("player ks", "player.ks") >= 0 && editor.fuzzy(" ", "x") >= 0 && editor.fuzzy("", "x") == 0)
	for pair in ([][2]string{{"ks player", "player.ks"}, {"playerss", "player.ks"}, {"a", ""}, {"ñ", "abc"}}) { testing.expectf(t, editor.fuzzy(pair[0], pair[1]) == -1, "%q in %q", pair[0], pair[1]) }
}

@(test)
looking_for_anything :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		coins := strings.repeat("a coin\r\n", 600, context.temp_allocator)
		open_project({"main.nscn", MAIN}, {"slime.nscn", SLIME}, {"slime.ks", SLIME_KS}, {"enemies/slime_king.ks", "extends Node\nfunc f():\n\tprint(\"Rápido\")\n"}, {"notes.txt", coins}, {"art/slime.png", "speed"})
		testing.expect(t, editor.open_scene("main.nscn"))
		is :: proc(h: editor.Hit, kind: editor.Hit_Kind, text: string) -> bool { return h.kind == kind && h.text == text }
		any :: proc(hits: []editor.Hit, kind: editor.Hit_Kind, text: string) -> bool { for h in hits { if is(h, kind, text) { return true } }; return false }

		hits := editor.search_find("slime")
		testing.expect(t, hits[0].kind == .File && strings.has_prefix(hits[0].text, "slime."))
		testing.expect(t, any(hits, .File, "slime_king.ks") && any(hits, .Node, "Slime1") && !any(hits, .Node, "Box"))
		for i in 1 ..< len(hits) { testing.expect(t, hits[i - 1].score >= hits[i].score) }
		hits = editor.search_find("slime king")
		testing.expect(t, len(hits) > 0 && hits[0].path == "enemies/slime_king.ks" && hits[0].hint == "enemies")
		// the orders, first the others; and only them
		testing.expect(t, any(editor.search_find("undo"), .Command, "Undo"))
		hits = editor.search_find("> UND")
		testing.expect(t, len(hits) > 0 && is(hits[0], .Command, "Undo") && hits[0].cmd == .Undo)
		testing.expect(t, len(editor.search_find(">")) == editor.HITS_MOST || len(editor.search_find(">")) == len(editor.COMMANDS))
		// the nodes, and where they are
		hits = editor.search_find("@eye")
		testing.expect(t, len(hits) == 1 && is(hits[0], .Node, "Eye") && strings.has_prefix(hits[0].hint, "Slime1 "))
		testing.expect_value(t, len(editor.search_find("@")), 9)
		// a line of the open script
		testing.expect(t, len(editor.search_find(":3")) == 0)
		editor.open_script("slime.ks")
		testing.expect(t, editor.search_find(":3")[0].line == 2 && editor.search_find(":999")[0].line == len(editor.ed.doc.lines) - 1 && len(editor.search_find(":0")) == 0 && len(editor.search_find(":x")) == 0)
		// nothing yet: what is open, and the last ones
		editor.search_note_file("enemies/slime_king.ks"); editor.search_note_file("gone.ks"); editor.search_note_file("notes.txt")
		hits = editor.search_find("")
		testing.expect(t, len(hits) == 3 && hits[0].path == "slime.ks" && hits[1].path == "notes.txt" && hits[2].path == "enemies/slime_king.ks")
		for i in 0 ..< 40 { editor.search_note_file(fmt.tprintf("f%d", i % 20)) }
		testing.expect(t, len(editor.sr.recent) == 12 && editor.sr.recent[0] == "f19" && editor.sr.recent[11] == "f8")

		// inside the files: with what is not saved yet, and without what is not text
		editor.doc_insert(editor.ed.doc, "var fast_speed = 1\n")
		hits = editor.search_find("#SPEED")
		testing.expect_value(t, len(hits), 2)
		testing.expect(t, hits[0].path == "slime.ks" && hits[0].line == 0 && hits[0].text == "var fast_speed = 1" && hits[1].line == 2)
		testing.expect_value(t, hits[1].text[hits[1].lit.x:hits[1].lit.y], "speed")
		hits = editor.search_find("# rapido")
		testing.expect(t, len(hits) == 1 && hits[0].line == 2 && hits[0].text == "print(\"Rápido\")" && hits[0].text[hits[0].lit.x:hits[0].lit.y] == "Rápido")
		testing.expect(t, len(editor.search_find("#")) == 0 && len(editor.search_find("#zzz")) == 0)
		hits = editor.search_find("#coin")
		testing.expect(t, len(hits) == editor.INSIDE_MOST && editor.inside.more && hits[499].line == 499 && hits[0].text == "a coin")
		hits = editor.search_find("#position")
		testing.expect(t, len(hits) == 2 && !editor.inside.more && hits[0].path == "main.nscn" && hits[0].line == 2)
		close_project()
	})
}

@(test)
a_line_of_a_file :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		open_project({"main.nscn", MAIN}, {"slime.nscn", SLIME}, {"slime.ks", SLIME_KS}, {"lang/texts.nlf", "languages = en, es\n\n[start]\nen = Start\nes = Empezar\n\n[stop]\nen = Stop\n"}, {"project.nuvia", "name = x\nmain_scene = main.nscn\ntranslations = lang/texts.nlf\n"})
		testing.expect(t, editor.open_scene("main.nscn"))
		ed := &editor.ed
		editor.open_line("slime.ks", 2)
		testing.expect(t, ed.doc != nil && ed.doc.path == "slime.ks" && ed.doc.cy == 2 && ed.tab == .Script)
		editor.open_line("main.nscn", 5) // the position of Box
		testing.expect(t, ed.selected == get("Box") && ed.tab == .Scene && !ed.view3d)
		editor.open_line("main.nscn", 3)
		testing.expect(t, ed.selected == get("Slime1/Extra"))
		editor.open_line("slime.nscn", 3) // of a scene that is not open: the colour of Body
		editor.do_later()
		testing.expect(t, ed.scene_path == "slime.nscn" && ed.selected != nil && ed.selected == get("Body"))
		editor.open_line("lang/texts.nlf", 7)
		testing.expect(t, ed.tab == .Text && editor.tr.next.key == "stop" && editor.tr.next.lang == "en")
		editor.open_line("project.nuvia", 1)
		testing.expect(t, ed.settings.open)
		editor.settings_close()
		close_project()
	})
}

@(test)
the_rows_that_are_seen :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		open_project({"main.nscn", MAIN}, {"slime.nscn", SLIME}, {"slime.ks", SLIME_KS}, {"art/big/a.png", "x"}, {"art/b.png", "x"}, {"art/b.es.png", "x"})
		testing.expect(t, editor.open_scene("main.nscn"))
		ed := &editor.ed
		tree :: proc(filter: string) -> string {
			editor.tree_show(filter)
			s := ""
			for r in editor.ed.tree_rows { s = fmt.tprintf("%s%d%s ", s, r.depth, r.node.name) }
			return s
		}
		testing.expect_value(t, tree(""), "0Main 1Slime1 1Box 2Name 1Last ") // what another scene brought is folded
		ed.tree_folded[get("Slime1")] = false
		ed.tree_folded[get("Box")] = true
		testing.expect_value(t, tree(""), "0Main 1Slime1 2Body 3Tag 2Eye 2Extra 1Box 1Last ")
		ed.tree_folded[get("Slime1")] = true
		testing.expect_value(t, tree("tag"), "0Main 1Slime1 2Body 3Tag ") // a filter looks also in what is folded
		testing.expect_value(t, tree("box"), "0Main 1Box ")
		testing.expect_value(t, tree("ma"), "0Main ")
		testing.expect_value(t, tree("zzz"), "")

		files :: proc() -> string {
			editor.files_show()
			s := ""
			for r in editor.ed.files_shown { s = fmt.tprintf("%s%d%s ", s, r.depth, r.name) }
			return s
		}
		testing.expect_value(t, files(), "0art 1big 2a.png 1b.png 0main.nscn 0slime.ks 0slime.nscn ")
		editor.fold_folder("art/big", true)
		testing.expect_value(t, files(), "0art 1big 1b.png 0main.nscn 0slime.ks 0slime.nscn ")
		editor.fold_folder("art", true)
		testing.expect_value(t, files(), "0art 0main.nscn 0slime.ks 0slime.nscn ")
		editor.fold_folder("art", false)
		editor.fold_folder("art/big", false)
		close_project()
	})
}

@(test)
the_arrows_reach_every_type_of_node :: proc(t: ^testing.T) {
	saved := editor.np
	defer editor.np = saved
	editor.np = {}
	append(&editor.np.favorites, engine.Node_Kind.Sprite2D, engine.Node_Kind.Label)
	append(&editor.np.recents, engine.Node_Kind.Label)
	defer { delete(editor.np.favorites); delete(editor.np.recents) }
	walk :: proc(rows: []editor.Type_Row, step: int) -> (n: int) {
		for n = 1; n < 1000; n += 1 {
			at := editor.type_at(rows, step)
			if rows[at] == editor.np.sel { return }
			editor.np.sel = rows[at]
		}
		return
	}
	rows, names := editor.type_rows(""), 0
	for r in rows { if !r.title { names += 1 } }
	testing.expect_value(t, names, len(engine.Node_Kind) + 3)
	editor.np.sel = rows[1]
	testing.expect_value(t, walk(rows, 1), names)
	testing.expect(t, editor.np.sel == rows[len(rows) - 1])
	testing.expect_value(t, walk(rows, -1), names)
	testing.expect(t, editor.np.sel == rows[1])
	// it stays in the same type when its section goes away
	clear(&editor.np.favorites)
	rows = editor.type_rows("")
	testing.expect_value(t, rows[editor.type_at(rows, 0)].kind, engine.Node_Kind.Sprite2D)
	rows = editor.type_rows("rope 3d")
	testing.expect(t, len(rows) == 2 && rows[1].kind == .Joint3D)
	testing.expect_value(t, editor.type_at(rows, 0), 1)
	testing.expect_value(t, editor.type_at(editor.type_rows("zzz"), 1), -1)
}

@(test)
several_nodes_go_together :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		TWO :: "[Node2D] Main\n    [Node2D] Arm\n        position = Vec2(100, 50)\n        rotation = 90\n        scale = Vec2(2, 2)\n        [ColorRect] Hand\n            position = Vec2(10, 0)\n        [ColorRect] Ring\n            position = Vec2(0.1, 0.7)\n    [ColorRect] Out\n        position = Vec2(100, 70)\n    [ColorRect] Still\n        locked = true\n    [Node3D] Solid\n"
		open_project({"main.nscn", TWO})
		defer close_project()
		editor.open_scene("main.nscn")
		before := strings.clone(now(), context.temp_allocator)
		place :: proc(path: string) -> engine.Vec2 { return engine.node_global_transform(get(path)).o }

		// one goes as far in the world as the others, whatever it is in; what is inside another one goes with it
		choose("Arm", "Arm/Hand", "Still", "Solid", "Out")
		arm, hand, out := place("Arm"), place("Arm/Hand"), place("Out")
		editor.grip_take()
		testing.expect_value(t, len(editor.grip.all), 2)
		editor.grip_move({30, -5, 0})
		for m, i in ([3]string{"Arm", "Arm/Hand", "Out"}) {
			was := [3]engine.Vec2{arm, hand, out}
			gone := place(m) - was[i]
			testing.expectf(t, abs(gone.x - 30) < 0.001 && abs(gone.y + 5) < 0.001, "%s went %v", m, gone)
		}
		testing.expect_value(t, get("Still").position, engine.Vec2{})
		testing.expect_value(t, get("Solid").pos3, engine.Vec3{})
		// back where it was, or with Esc: not one digit is different
		editor.grip_move({})
		testing.expect_value(t, now(), before)
		editor.grip_move({1.3, 2.7, 0})
		testing.expect(t, now() != before)
		testing.expect(t, editor.grip_cancel(), "there was something to put back")
		testing.expect_value(t, now(), before)
		testing.expect(t, !editor.grip_cancel(), "and now there is not")

		// inside something that is turned and twice as big
		choose("Arm/Ring", "Arm/Hand")
		hand = place("Arm/Hand")
		ring := place("Arm/Ring")
		editor.grip_take()
		editor.grip_move({0, 20, 0})
		testing.expect(t, abs(place("Arm/Hand").y - hand.y - 20) < 0.001 && abs(place("Arm/Ring").y - ring.y - 20) < 0.001)
		testing.expect(t, abs(get("Arm/Hand").position.x - 20) < 0.001, "twenty of the world are ten of its own")
		editor.grip_cancel()

		// each one turns and grows around its own place
		choose("Arm", "Out")
		editor.grip_take()
		editor.grip_turn(400)
		testing.expect_value(t, get("Arm").rotation, 490)
		testing.expect_value(t, get("Out").rotation, 400)
		editor.grip_cancel()
		editor.grip_take()
		editor.grip_scale(1.52, {0, 1}, true)
		testing.expect_value(t, get("Arm").scale, engine.Vec2{3, 3})
		testing.expect_value(t, get("Out").scale, engine.Vec2{1.5, 1.5})
		testing.expect_value(t, place("Out"), out)
		editor.grip_scale(0, {0, 1}, true) // never to nothing
		testing.expect_value(t, get("Out").scale, engine.Vec2{0.1, 0.1})
		editor.grip_cancel()
		testing.expect_value(t, now(), before)
	})
}

@(test)
solids_go_together :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		open_project({"main.nscn", "[Node3D] Main\n    [Node3D] Turned\n        position = Vec3(5, 0, 0)\n        rotation = Vec3(0, 90, 0)\n        scale = Vec3(2, 2, 2)\n        [Mesh3D] In\n            position = Vec3(1, 0, 0)\n    [Mesh3D] Out\n        rotation = Vec3(30, 0, 0)\n"})
		defer close_project()
		editor.open_scene("main.nscn")
		before := strings.clone(now(), context.temp_allocator)
		choose("Out", "Turned/In")
		in_at, out_at := editor.node_place3(get("Turned/In")), editor.node_place3(get("Out"))
		editor.grip_take()
		editor.grip_move({0, 3, 1})
		testing.expect(t, engine.vlen(editor.node_place3(get("Turned/In")) - in_at - {0, 3, 1}) < 0.001)
		testing.expect(t, engine.vlen(editor.node_place3(get("Out")) - out_at - {0, 3, 1}) < 0.001)
		editor.grip_cancel()
		testing.expect_value(t, now(), before)
		// a quarter of a turn around the vertical of the world, for what is inside something turned as well
		up_in, up_out := engine.mat_col(engine.node_global_matrix3(get("Turned/In")), 2), engine.mat_col(engine.node_global_matrix3(get("Out")), 2)
		editor.grip_take()
		editor.grip_turn_around({0, 1, 0}, 90 * engine.DEG)
		for m, i in ([2]string{"Turned/In", "Out"}) {
			was := [2]engine.Vec3{up_in, up_out}
			is := engine.vnorm(engine.mat_col(engine.node_global_matrix3(get(m)), 2))
			want := engine.vnorm(engine.Vec3{was[i].z, was[i].y, -was[i].x})
			testing.expectf(t, engine.vlen(is - want) < 0.001, "%s looks to %v, not to %v", m, is, want)
		}
		editor.grip_scale(2, {1}, false)
		testing.expect_value(t, get("Out").scale3, engine.Vec3{1, 2, 1})
		editor.grip_cancel()
		testing.expect_value(t, now(), before)
	})
}

@(test)
what_is_seen_of_a_solid :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		open_project({"main.nscn", "[Node3D] Main\n    [Mesh3D] Box\n        position = Vec3(0, 1, 0)\n    [Zone3D] Ball\n        position = Vec3(4, 1, 0)\n        size = Vec3(2, 2, 2)\n        shape = \"sphere\"\n    [Walker3D] Hero\n        position = Vec3(-4, 0, 0)\n    [Lamp3D] Lamp\n        position = Vec3(0, 3, 0)\n    [Zone3D] Hidden\n        position = Vec3(0, 1, 3)\n        size = Vec3(0.4, 0.4, 0.4)\n        visible = false\n"})
		defer close_project()
		editor.open_scene("main.nscn")
		editor.ed.viewport = {316, 100, 800, 600}
		editor.ed.cam3_target, editor.ed.cam3_dist, editor.ed.cam3_yaw, editor.ed.cam3_pitch = {0, 1, 0}, 12, 0, 0 // from the front
		v := editor.view3()

		// from a place to the view, and back
		for p in ([4]engine.Vec3{{0, 1, 0}, {4, 1, 0}, {-3, 2.5, -20}, {2, 0, 11}}) {
			at, ok := engine.view_point(&v, p)
			from, way := engine.view_ray(&v, at)
			aside := engine.vlen(engine.vcross(p - from, way))
			testing.expectf(t, ok && aside < 0.001, "%v is at %v, and what is seen there goes %v aside", p, at, aside)
		}
		middle, _ := engine.view_point(&v, {0, 1, 0})
		testing.expect(t, abs(middle.x - 400) < 0.01 && abs(middle.y - 300) < 0.01)
		_, behind := engine.view_point(&v, {0, 1, 13})
		testing.expect(t, !behind)
		// a line that ends behind the camera is cut there, and is not lost
		a, b, seen := engine.view_line(&v, {1, 1, 0}, {1, 1, 100})
		first, _ := engine.view_point(&v, {1, 1, 0})
		testing.expect(t, seen && a == first && b.x > 800 && abs(b.y - 300) < 0.01)
		_, _, seen = engine.view_line(&v, {1, 1, 13}, {5, 1, 100})
		testing.expect(t, !seen)

		pick :: proc(v: ^engine.View, p: engine.Vec3) -> string {
			at, _ := engine.view_point(v, p)
			n, _ := editor.pick3d(v, at)
			return n == nil ? "" : n.name
		}
		testing.expect_value(t, pick(&v, {0.2, 1.2, 0}), "Box")
		testing.expect_value(t, pick(&v, {5, 1, 0}), "Ball") // its edge
		testing.expect_value(t, pick(&v, {4.65, 1.4, 0}), "") // one can go through it to what is behind
		testing.expect_value(t, pick(&v, {-4 + get("Hero").radius, 0.8, 0}), "Hero")
		testing.expect_value(t, pick(&v, {0, 3, 0}), "Lamp")
		testing.expect_value(t, pick(&v, {0.2, 1.2, 3.2}), "Box") // what is hidden is not there
		get("Hidden").visible = true
		testing.expect_value(t, pick(&v, {0.2, 1.2, 3.2}), "Hidden") // and it was nearer
		get("Hidden").visible = false

		// a rectangle takes what it touches, with its real size
		take :: proc(v: ^engine.View, a, b: engine.Vec3) -> string {
			p, _ := engine.view_point(v, a)
			q, _ := engine.view_point(v, b)
			corner := [2]i32{editor.ed.viewport.x, editor.ed.viewport.y}
			editor.marquee_begin(0, 0, false)
			editor.ed.marq_a, editor.ed.marq_b = corner + {i32(p.x), i32(p.y)}, corner + {i32(q.x), i32(q.y)}
			editor.marquee_finish_3d()
			names := make([dynamic]string, context.temp_allocator)
			for n in editor.sel_all() { append(&names, n.name) }
			return strings.join(names[:], " ", context.temp_allocator)
		}
		testing.expect_value(t, take(&v, {4.7, 2.5, 0}, {6, 0, 0}), "Ball")
		testing.expect_value(t, take(&v, {-5, 1.6, 0}, {1, 0.1, 0}), "Box Hero")
		testing.expect_value(t, take(&v, {-0.4, 3.4, 0}, {0.4, 2.6, 0}), "Lamp")

		// what is chosen, in the middle and whole
		choose("Ball", "Hero")
		editor.fit_selection() // in the 2D view there is nothing of them
		editor.ed.view3d = true
		editor.fit_selection()
		v = editor.view3()
		for e in editor.edges3(get("Ball")) { p, ok := engine.view_point(&v, e[0]); testing.expect(t, ok && p.x > 0 && p.y > 0 && p.x < 800 && p.y < 600) }
		testing.expect(t, abs(editor.ed.cam3_target.x - 0.5) < 0.6 && editor.ed.cam3_dist < 13)
	})
}

@(test)
tiles_without_holes :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		open_project({"main.nscn", "[Node2D] Main\n    [TileMap] Level\n        map = \"1,1,1\"\n"})
		defer close_project()
		editor.open_scene("main.nscn")
		level := get("Level")
		editor.paint_line(level, {0, 2}, {6, 5}, 4)
		for x in 0 ..= 6 { testing.expectf(t, engine.tm_get(level, x, 2 + int(f32(x) / 2 + 0.5)) == 4, "there is a hole at %d", x) }
		editor.paint_line(level, {2, 0}, {0, 0}, -1)
		testing.expect_value(t, engine.tm_get(level, 1, 0), -1)
		editor.paint_line(level, {9, 9}, {9, 9}, 3)
		testing.expect_value(t, engine.tm_get(level, 9, 9), 3)
	})
}

@(test)
solid_tiles_from_the_sheet :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		open_project({"main.nscn", "[Node2D] Main\n    [TileMap] Level\n        solid_tiles = \"7, 2,2\"\n        map = \"1,1,1\"\n    [Node2D] Other\n"})
		defer close_project()
		editor.open_scene("main.nscn")
		level := get("Level")
		choose("Level")
		editor.tile_solid(level, 3) // in order, and each one once
		testing.expect_value(t, level.solid_tiles, "2,3,7")
		editor.tile_solid(level, 2)
		testing.expect_value(t, level.solid_tiles, "3,7")
		editor.tile_solid(level, 3)
		editor.tile_solid(level, 7)
		testing.expect_value(t, level.solid_tiles, "")
		testing.expect_value(t, len(level.solid_ids), 0)

		testing.expect(t, editor.brush_map() == nil, "there is a brush without its tool")
		editor.ed.tool = .Paint
		testing.expect(t, editor.brush_map() == level)
		level.locked = true
		testing.expect(t, editor.brush_map() == nil, "a locked map can be painted")
		choose("Other")
		testing.expect(t, editor.brush_map() == nil, "something that is not a map can be painted")
	})
}
