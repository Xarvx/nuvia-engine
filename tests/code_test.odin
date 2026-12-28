package tests

import "core:fmt"
import "core:math/rand"
import "core:reflect"
import "core:slice"
import "core:strings"
import "core:testing"
import "../src/editor"
import "../src/engine"
import ks "../src/kscript"

// The script editor: its text, what is undone, several cursors, and what it knows of the names.

@(private = "file")
Spot :: editor.Spot

@(private = "file")
says :: proc(t: ^testing.T, d: ^editor.Doc, want: string, loc := #caller_location) {
	testing.expect_value(t, editor.doc_text(d), want, loc)
}

@(private = "file")
types :: proc(d: ^editor.Doc, text: string) { for i in 0 ..< len(text) { editor.doc_text_input(d, text[i:i + 1]) } }

@(private = "file")
enter :: proc(d: ^editor.Doc) { editor.edit_start(d); editor.each_cursor(d, proc(d: ^editor.Doc, _: rawptr) { editor.doc_enter(d) }) }

@(private = "file")
back :: proc(d: ^editor.Doc, word := false) {
	editor.edit_start(d)
	if word { editor.each_cursor(d, proc(d: ^editor.Doc, _: rawptr) { editor.doc_backspace(d, true) }) } else { editor.each_cursor(d, proc(d: ^editor.Doc, _: rawptr) { editor.doc_backspace(d, false) }) }
}

// Thousands of changes anywhere, against a text that is changed in the simplest way; and all of them undone, and done again.
@(test)
a_script_and_its_history :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		defer close_project()
		at_byte :: proc(text: string, at: Spot) -> int {
			i := 0
			for _ in 0 ..< at.y { i += strings.index_byte(text[i:], '\n') + 1 }
			return i + at.x
		}
		PUT := [?]string{"", "x", "one", "\n", "a\nb", "\n\n", "    if y:\n        z\n", "ñ", "日本"}
		plain := "func a():\n    pass\n\nvar b = 3\n"
		d := editor.doc_new("a.ks", plain)
		defer editor.doc_free(d)
		rand.reset(7)
		said := make([dynamic]string, context.temp_allocator)
		append(&said, plain)
		for i in 0 ..< 1500 {
			any_spot :: proc(d: ^editor.Doc) -> Spot { // never in the middle of a letter
				y := rand.int_max(len(d.lines))
				at := rand.int_max(len(d.lines[y]) + 1)
				for at > 0 && at < len(d.lines[y]) && d.lines[y][at] & 0xC0 == 0x80 { at -= 1 }
				return {y, at}
			}
			a, b := any_spot(d), any_spot(d)
			if editor.spot_less(b, a) { a, b = b, a }
			if b.y > a.y + 3 { b = {a.y, len(d.lines[a.y])} }
			put := rand.choice(PUT[:])
			from, to := at_byte(plain, a), at_byte(plain, b)
			if from == to && put == "" { continue }
			editor.edit_start(d)
			end := editor.change(d, a, b, put)
			plain = strings.concatenate({plain[:from], put, plain[to:]}, context.temp_allocator)
			if !testing.expect_value(t, editor.doc_text(d), plain) || !testing.expect_value(t, at_byte(plain, end), from + len(put)) { return }
			append(&said, plain)
		}
		testing.expect(t, len(said) > 1300 && d.done == len(said) - 1)
		#reverse for want in said[:len(said) - 1] { editor.doc_undo(d); if !testing.expect_value(t, editor.doc_text(d), want) { return } }
		editor.doc_undo(d)
		testing.expect(t, d.done == 0 && !editor.doc_dirty(d))
		for want in said[1:] { editor.doc_redo(d); if !testing.expect_value(t, editor.doc_text(d), want) { return } }
		for _ in 0 ..< 20 { editor.doc_undo(d) }
		editor.edit_start(d)
		editor.change(d, {}, {}, "new ") // what was undone cannot come back
		testing.expect(t, d.done == len(d.edits) && d.done == len(said) - 20)
	})
}

@(test)
what_is_tied_to_a_line_goes_with_it :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		defer close_project()
		d := editor.doc_new("a.ks", "one\ntwo\n    three\nfour\r\n")
		defer editor.doc_free(d)
		testing.expect(t, d.crlf && len(d.lines) == 5)
		stops :: proc() -> []int { list := make([dynamic]int, context.temp_allocator); for y in editor.dbg.breaks["a.ks"] { append(&list, y) }; slice.sort(list[:]); return list[:] }
		editor.dbg_set("a.ks", 1, true)
		editor.dbg_set("a.ks", 2, true)
		append(&d.diags, editor.Diag{line = 2, msg = strings.clone("wrong"), hint = strings.clone("")})
		editor.edit_start(d)
		editor.change(d, {0, 0}, {0, 0}, "zero\n") // over them
		testing.expect(t, slice.equal(stops(), []int{2, 3}) && d.diags[0].line == 3)
		editor.edit_start(d)
		editor.change(d, {3, 4}, {3, 4}, "\n    ") // where the text of that one begins: it goes on being of the text
		testing.expect(t, slice.equal(stops(), []int{2, 4}) && d.diags[0].line == 4)
		editor.edit_start(d)
		editor.change(d, {2, 0}, {3, 0}, "") // the line is gone, and what it had
		testing.expect(t, slice.equal(stops(), []int{3}) && d.diags[0].line == 3)
		editor.cursor_to(d, {3, 6})
		editor.move_lines(d, -1)
		testing.expect(t, slice.equal(stops(), []int{2}) && len(d.diags) == 1 && editor.cursor(d) == {2, 6})
		says(t, d, "zero\none\n    three\n    \nfour\n")
		editor.move_lines(d, 1)
		says(t, d, "zero\none\n    \n    three\nfour\n")
		testing.expect(t, slice.equal(stops(), []int{3}) && editor.cursor(d) == {3, 6})
	})
}

@(test)
writing_code :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		defer close_project()
		start :: proc(t: ^testing.T, text: string, at: Spot) -> ^editor.Doc { d := editor.doc_new("a.ks", text); editor.cursor_to(d, at); return d }
		{ // blocks
			d := start(t, "", {})
			defer editor.doc_free(d)
			types(d, "func a():")
			enter(d); types(d, "if x:  # a comment")
			enter(d); types(d, "return")
			enter(d); types(d, "pass")
			enter(d); types(d, "b = [")
			enter(d); types(d, "1")
			says(t, d, "func a():\n    if x:  # a comment\n        return\n    pass\nb = [\n    1\n]")
			back(d); back(d) // a whole step
			says(t, d, "func a():\n    if x:  # a comment\n        return\n    pass\nb = [\n\n]")
			for _ in 0 ..< 60 { editor.doc_undo(d) }
			says(t, d, "")
			testing.expect(t, !editor.doc_dirty(d))
		}
		{ // pairs
			d := start(t, "say hello\nit", {})
			defer editor.doc_free(d)
			editor.choose(d, {0, 4}, {0, 9})
			types(d, "\"")
			says(t, d, "say \"hello\"\nit")
			testing.expect_value(t, editor.sel_text(d), "hello")
			editor.cursor_to(d, {1, 2})
			types(d, "'s")
			says(t, d, "say \"hello\"\nit's")
			enter(d); types(d, "f(\"a)\", [1])") // what is closed by itself is not written twice
			says(t, d, "say \"hello\"\nit's\nf(\"a)\", [1])")
			enter(d); types(d, "({["); back(d); back(d); back(d)
			says(t, d, "say \"hello\"\nit's\nf(\"a)\", [1])\n")
			types(d, "# don't (")
			says(t, d, "say \"hello\"\nit's\nf(\"a)\", [1])\n# don't (")
		}
		{ // several cursors
			d := start(t, "x\ny\nz", {0, 1})
			defer editor.doc_free(d)
			editor.caret_vertical(d, 1); editor.caret_vertical(d, 1)
			testing.expect_value(t, len(d.carets), 2)
			types(d, "(");   says(t, d, "x()\ny()\nz()")
			types(d, "1");   says(t, d, "x(1)\ny(1)\nz(1)")
			types(d, ")");   says(t, d, "x(1)\ny(1)\nz(1)")
			for _ in 0 ..< 3 { back(d) }
			says(t, d, "x\ny\nz")
			types(d, "["); back(d)
			says(t, d, "x\ny\nz")
			enter(d)
			says(t, d, "x\n\ny\n\nz\n")
			editor.doc_undo(d)
			says(t, d, "x\ny\nz")
			testing.expect_value(t, len(d.carets), 2)
			types(d, "ñ"); editor.doc_text_input(d, "日")
			says(t, d, "xñ日\nyñ日\nzñ日")
			back(d); back(d)
			says(t, d, "x\ny\nz")
			editor.caret_toggle(d, {1, 1}); editor.caret_toggle(d, {2, 1}); editor.caret_toggle(d, {0, 1})
			testing.expect(t, len(d.carets) == 0)
		}
		{ // the same word in several places
			d := start(t, "hp = hp - 1\nif hp < 0:\n    HP = php", {0, 1})
			defer editor.doc_free(d)
			for _ in 0 ..< 9 { editor.caret_next_same(d) }
			testing.expect_value(t, len(d.carets), 3) // hp, hp, hp, and the one inside of php
			types(d, "life")
			says(t, d, "life = life - 1\nif life < 0:\n    HP = plife")
			editor.doc_undo(d)
			says(t, d, "hp = hp - 1\nif hp < 0:\n    HP = php")
			testing.expect_value(t, len(d.carets), 3)
		}
		{ // lines
			d := start(t, "a\n    b\n\nc", {1, 5})
			defer editor.doc_free(d)
			editor.duplicate_lines(d);              says(t, d, "a\n    b\n    b\n\nc")
			editor.toggle_comment(d);               says(t, d, "a\n    b\n    # b\n\nc")
			editor.choose(d, {0, 0}, {5 - 1, 1}); editor.toggle_comment(d)
			says(t, d, "# a\n#     b\n#     # b\n\n# c")
			editor.toggle_comment(d);               says(t, d, "a\n    b\n    # b\n\nc")
			editor.indent_lines(d, false);          says(t, d, "    a\n        b\n        # b\n\n    c")
			editor.indent_lines(d, true); editor.indent_lines(d, true)
			says(t, d, "a\nb\n# b\n\nc")
			editor.cursor_to(d, {2, 1}); editor.delete_lines(d)
			says(t, d, "a\nb\n\nc")
			editor.choose(d, {2, 0}, {3, 1}); editor.delete_lines(d)
			says(t, d, "a\nb")
			editor.new_line(d, above = false); types(d, "z"); editor.new_line(d, above = true); types(d, "y")
			says(t, d, "a\nb\ny\nz")
			editor.cursor_to(d, {1, 0}); editor.select_lines(d); testing.expect_value(t, editor.sel_text(d), "b\n")
		}
		{ // tabs, if that is how it is written
			d := start(t, "if a:\n\tb", {1, 2})
			defer editor.doc_free(d)
			enter(d); types(d, "if c:"); enter(d); types(d, "d")
			says(t, d, "if a:\n\tb\n\tif c:\n\t\td")
			testing.expect(t, editor.visual_col(d.lines[3][:], 3) == 9 && editor.byte_at_col(d.lines[3][:], 5) == 1)
			back(d); back(d)
			says(t, d, "if a:\n\tb\n\tif c:\n\t")
		}
	})
}

// The brackets that go together, and those that are in a text.
@(test)
brackets_that_go_together :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		defer close_project()
		d := editor.doc_new("a.ks", "f(\")\", [1,\n  2], g()) # )\nx)")
		defer editor.doc_free(d)
		pair :: proc(d: ^editor.Doc, at: Spot) -> Spot { editor.cursor_to(d, at); _, b, ok := editor.bracket_pair(d); return ok ? b : {-1, -1} }
		testing.expect_value(t, pair(d, {0, 1}), Spot{1, 9})
		testing.expect_value(t, pair(d, {1, 10}), Spot{0, 1})
		testing.expect_value(t, pair(d, {0, 7}), Spot{1, 3})
		testing.expect_value(t, pair(d, {0, 3}), Spot{-1, -1})
		testing.expect_value(t, pair(d, {2, 1}), Spot{-1, -1})
	})
}

// Every method that a value has, with what it says it is for.
@(test)
the_methods_of_each_value :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		it := &engine.g.interp
		some := [ks.Type]ks.Value{.Any = nil, .Bool = true, .Int = i64(1), .Float = 1.5, .String = "text", .Vec2 = ks.Vec2{1, 2}, .Vec3 = ks.Vec3{1, 2, 3}, .Array = nil, .Dict = nil, .Callable = nil, .Signal = nil, .Object = nil}
		some[.Array], some[.Dict] = ks.new_array(), ks.new_dict()
		for v, type in some {
			if v == nil { continue }
			names := make([dynamic]string, context.temp_allocator)
			ks.method_names(type, &names)
			for name, m in reflect.enum_field_names(ks.Method) {
				has := true // with any number of arguments
				for n in 0 ..= 4 { _, known := ks.value_method(it, v, ks.Method(m), make([]ks.Value, n, context.temp_allocator), 1); has &&= known }
				testing.expectf(t, has == slice.contains(names[:], name), "%v.%s(): %v", type, name, has)
				if _, told := editor.doc_lookup(name, ""); has && name != "push_back" && name != "strip_edges" { testing.expectf(t, told, "%s() has no card", name) }
			}
		}
		delete(it.error, it.memory)
		it.error, it.failed = "", false
	})
}

@(private = "file")
HERO :: `extends Walker2D

## How fast it goes.
## Usage: speed = 200
@export var speed: float = 120.0
@export
var título = "Año"
var body: Node2D = $Body
@ready var bar = $"Health Bar"
const START := Vec2(3, 4)
signal hurt(damage: int, by)

## Loses life.
## {hit(3)}
func hit(damage: int, by = null) -> bool:
    var left = 3 - damage
    for i in range(3):
        var step = i * 2
        pass
    var eye = body.get_node("Eye")
    return left < 0  # it's over

func _process(delta):
    var dir = Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
    velocity = dir.normalized() * speed

`

@(private = "file")
STAGE :: "[Node2D] Main\n    [Walker2D] Hero\n        script = \"hero.ks\"\n        [Sprite2D] Body\n            [Label] Eye\n        [ColorRect] Health Bar\n    [Camera2D] Eyes\n        script = \"eyes.ks\"\n"

@(private = "file")
hero :: proc() -> ^editor.Doc {
	open_project({"project.nuvia", "name = \"T\"\nmain_scene = \"main.nscn\"\ninput.jump = Space\nautoload.Points = points.ks\n"}, {"main.nscn", STAGE}, {"hero.ks", HERO},
		{"eyes.ks", "extends Camera2D\nvar far = 3\n## Looks there.\nfunc look(where: Vec2):\n    pass\n"}, {"points.ks", "extends Node\nvar total = 0\n"}, {"sounds/hop.ogg", ""})
	editor.open_scene("main.nscn")
	editor.open_script("hero.ks")
	return editor.ed.doc
}

// The place of a text of the script; it may be told how many letters after its beginning.
@(private = "file")
at :: proc(d: ^editor.Doc, text: string, plus := 0) -> Spot {
	for l, y in d.lines { if i := strings.index(string(l[:]), text); i >= 0 { return {y, i + plus} } }
	return {}
}

// What the editor marks in a script: the line, how bad it is, and what it says.
@(test)
what_is_wrong_with_a_script :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		defer close_project()
		open_project({"main.ks", ""})
		marks :: proc(code: string) -> string {
			d := editor.doc_new("main.ks", code)
			defer editor.doc_free(d)
			editor.doc_diagnose(d)
			sb := strings.builder_make(context.temp_allocator)
			for g in d.diags { fmt.sbprintfln(&sb, "%d %v %s | %s", g.line + 1, g.sev, g.msg, g.hint) }
			return strings.to_string(sb)
		}
		CALLS :: "The engine calls these by itself: _ready, _process, _physics_process, _exit_tree."
		for c in ([][2]string{
			{"extends Node2D\nfunc _process(delta):\n    rotation += delta\n", ""},
			{"extends Node2D\nfunc _proces(delta):\n    rotation += delta\n", "2 Warning Nobody calls _proces(): did you mean _process()? | " + CALLS + "\n"},
			{"extends Node2D\nfunc process(delta):\n    pass\n", "2 Info Nobody calls process(): did you mean _process()? | " + CALLS + "\n"}, // it may be for another script
			{"extends Node2D\nfunc _on_play_pressed():\n    pass\n", "2 Info Nobody calls _on_play_pressed(): connect it to its signal in _ready(), like this: $Button.pressed.connect(_on_play_pressed) | " + CALLS + "\n"},
			{"extends Node2D\nfunc _ready():\n    $B.pressed.connect(_on_play_pressed)\nfunc _on_play_pressed():\n    pass\n", ""},
			{"extends Node2D\nfunc fire():\n    pass\nfunc _ready():\n    fire\n", "5 Error 'fire' alone does nothing: to call it, write fire() | See the KScript guide (docs/KSCRIPT.md).\n"},
			{"extends Node2D\nprint(1)\n", "2 Error 'print' cannot be here: outside the functions there are only extends, var, const, signal and func | Move it inside a function such as _ready().\n"},
			{"extends Node2D\nfunc _ready():\n    print(\"hi)\n", "3 Error This text is never closed: there is no \" at its end | Add the matching \" (or ') at the end of the text.\n"},
		}) { testing.expect_value(t, marks(c[0]), c[1]) }
	})
}

// A script that another program saved in UTF-16 is read, and what the editor saves is UTF-8.
@(test)
a_script_that_is_not_utf8 :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		defer close_project()
		wide := make([dynamic]u8, context.temp_allocator)
		append(&wide, 0xFF, 0xFE)
		for r in "var año = 1\r\n" { append(&wide, u8(r), u8(r >> 8)) }
		open_project({"main.ks", string(wide[:])})
		editor.open_script("main.ks")
		d := editor.ed.doc
		says(t, d, "var año = 1\n")
		editor.change(d, {0, len(d.lines[0])}, {0, len(d.lines[0])}, "2")
		testing.expect(t, editor.doc_save(d))
		data, _ := engine.read_file("build/test_project/main.ks", context.temp_allocator)
		testing.expect_value(t, string(data), "var año = 12\r\n")
	})
}

@(test)
what_a_script_declares :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		defer close_project()
		d := hero()
		sb := strings.builder_make(context.temp_allocator)
		for x in editor.doc_decls(d) { strings.write_string(&sb, x.inside ? "- " : ""); strings.write_string(&sb, x.text); strings.write_string(&sb, "\n") }
		testing.expect_value(t, strings.to_string(sb), "@export var speed: float\nvar título\nvar body: Node2D\n@ready var bar\nconst START\nsignal hurt(damage: int, by)\nfunc hit(damage: int, by = null) -> bool\n- var left\n- for i\n- var step\n- var eye\nfunc _process(delta)\n- var dir\n")
		names :: proc(list: []editor.Decl) -> string { out := make([dynamic]string, context.temp_allocator); for x in list { append(&out, x.name) }; return strings.join(out[:], " ", context.temp_allocator) }
		testing.expect_value(t, names(editor.locals_at(d, at(d, "var eye").y)), "eye left damage by")
		testing.expect_value(t, names(editor.locals_at(d, at(d, "velocity").y)), "dir delta")
		b := editor.doc_new("b.ks", "func a(x):\n    var one = 1\n    if x:\n        var two = 2\n        for i in 3:\n            var three = 3\n# far to the left\n\n            print(i)\n        print(two)\n    \n    var four = 4\n    for j in 2: print(j)\n    print(four)\n")
		defer editor.doc_free(b)
		LOCALS := [?][2]string{{"var one", "one x"}, {"var two", "two one x"}, {"for i", "i two one x"}, {"var three", "three i two one x"}, {"print(i)", "three i two one x"}, {"print(two)", "two one x"}, {"var four", "four one x"}, {"print(j)", "j four one x"}, {"print(four)", "four one x"}}
		for l in LOCALS { testing.expectf(t, names(editor.locals_at(b, at(b, l[0]).y)) == l[1], "%s: %s", l[0], names(editor.locals_at(b, at(b, l[0]).y))) }
		testing.expect_value(t, names(editor.locals_at(b, 10)), "one x") // where something is going to be written
		testing.expect_value(t, names(editor.locals_at(d, at(d, "signal").y)), "")
		f, inside := editor.func_at(d, at(d, "return").y)
		testing.expect(t, inside && f.name == "hit" && f.type == "bool" && len(editor.args_of(f)) == 2 && editor.args_of(f)[0].type == "int")
		c, ok := editor.card_at(d, at(d, "speed").y, at(d, "speed").x)
		testing.expect(t, !ok || c.sig != "") // of its own line there is little to say
		c, ok = editor.card_at(d, at(d, "* speed").y, at(d, "* speed", 3).x)
		testing.expect(t, ok && c.sig == "@export var speed: float" && c.desc == "How fast it goes." && c.example == "speed = 200")
		editor.cursor_to(d, editor.doc_end(d))
		types(d, "    hit(")
		use, arg, calls := editor.call_at(d)
		testing.expect(t, calls && arg == 0 && use == "hit(damage: int, by = null) -> bool")
		types(d, "Vec2(1, 2), ")
		use, arg, calls = editor.call_at(d)
		testing.expect(t, calls && arg == 1 && strings.has_prefix(use, "hit("))
	})
}

@(test)
what_is_known_of_a_value :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		defer close_project()
		d := hero()
		s := editor.scope_of(d, at(d, "return").y)
		VALUES := [?][2]string{
			{"3", "int"}, {"3.5", "float"}, {"-3.5", "float"}, {"'a'", "String"}, {"[1, 2]", "Array"}, {"{'a': 1}", "Dict"}, {"true", "bool"}, {"null", ""},
			{"speed", "float"}, {"título", "String"}, {"START", "Vec2"}, {"START.x", "float"}, {"PI", "float"}, {"hurt", "Signal"}, {"left", "int"}, {"i", ""}, {"step", ""},
			{"self", "Walker2D"}, {"position", "Vec2"}, {"velocity.length()", "float"}, {"velocity.normalized()", "Vec2"}, {"position.x", "float"}, {"3 * velocity", "Vec2"}, {"a + 1", ""},
			{"body", "Sprite2D"}, {"body.position", "Vec2"}, {"$Body", "Sprite2D"}, {"$Body/Eye", "Label"}, {"$Body.text", ""}, {"$Body/Eye.text", "String"}, {"$Body/Eye.text.to_upper()", "String"},
			{"bar", "ColorRect"}, {"bar.color", "Array"}, {"$\"Health Bar\"", "ColorRect"}, {"eye", "Label"}, {"get_node('Body/Eye')", "Label"}, {"$Nobody", "Node"},
			{"get_parent()", "Node2D"}, {"parent", "Node2D"}, {"$'../Eyes'", "Camera2D"}, {"$../Eyes.far", "int"}, {"get_parent().get_node(\"Eyes\").far", "int"},
			{"Points", "Node"}, {"Points.total", "int"}, {"Input", "Input"}, {"Input.mouse_position", "Vec2"}, {"Input.mouse_position.x", "float"}, {"Input.get_vector('a', 'b', 'c', 'd')", "Vec2"},
			{"Sprite2D.new()", "Sprite2D"}, {"Sprite2D.new().texture", "String"}, {"Vec3(1, 2, 3)", "Vec3"}, {"Vec3(1, 2, 3).normalized()", "Vec3"}, {"(START + START).x", "float"}, {"speed > 3", "bool"},
			{"START if left else 3", "Vec2"}, {"str(3)", "String"}, {"'a b'.split(' ')", "Array"}, {"[1][0]", ""}, {"hit(3)", "bool"}, {"Game.instantiate('main.nscn')", "Node2D"}, {"Game.instantiate('main.nscn').get_node('Eyes').far", "int"}, {"Game.instantiate(x)", "Node"}, {"Game.paused", "bool"}, {"Game.tween(self, 'x', 1, 2)", "Flux"},
		}
		for v in VALUES { testing.expectf(t, editor.known_name(editor.known_value(s, v[0])) == v[1], "%s: %q, and not %q", v[0], editor.known_name(editor.known_value(s, v[0])), v[1]) }
		s = editor.scope_of(d, at(d, "pass").y)
		testing.expect(t, editor.known_value(s, "i").type == .Int && editor.known_value(s, "step").type == .Int)
		BEFORE := [?][2]string{
			{"x = body", "Sprite2D"}, {"print($Body/Eye", "Label"}, {"if get_node('Body')", "Sprite2D"}, {"a[i + START", "Vec2"}, {"x = (START + START)", "Vec2"}, {"foo(1, body.get_node(\"Eye\")", "Label"},
			{"return self", "Walker2D"}, {"x = 3 + START.normalized()", "Vec2"}, {"x = [1, 2]", "Array"}, {"x = 'a'", "String"}, {"", ""}, {"+", ""}, {")", ""}, {"a.", ""}, {"'a", "String"},
		}
		for v in BEFORE { testing.expectf(t, editor.known_name(editor.known_before(s, v[0])) == v[1], "%s|: %q, and not %q", v[0], editor.known_name(editor.known_before(s, v[0])), v[1]) }
	})
}

@(test)
going_to_where_it_is_declared :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		defer close_project()
		d := hero()
		editor.cursor_to(d, editor.doc_end(d))
		editor.doc_insert(d, "    hit(3)\n    $\"../Eyes\".look(START)\n    Points.total += 1\n    Audio.play('sounds/hop.ogg')\n    get_node(\"eyes.ks\")\n    print(3)")
		go :: proc(d: ^editor.Doc, text: string, plus := 0) -> bool { p := at(d, text, plus); return editor.go_to(d, p.y, p.x) }
		where_ :: proc() -> (string, Spot) { return editor.ed.doc.path, editor.cursor(editor.ed.doc) }
		testing.expect(t, go(d, "hit(3)\n", 1) || go(d, "    hit(3)", 5))
		path, spot := where_()
		testing.expect(t, path == "hero.ks" && spot == at(d, "func hit", 5))
		testing.expect(t, go(d, "* speed", 4))
		_, spot = where_()
		testing.expect_value(t, spot, at(d, "speed: float"))
		testing.expect(t, go(d, "return left", 8))
		_, spot = where_()
		testing.expect_value(t, spot, at(d, "left = 3"))
		testing.expect(t, go(d, ".look(", 2))
		path, spot = where_()
		testing.expect(t, path == "eyes.ks" && spot == {3, 5})
		testing.expect(t, go(d, "Points.total", 8))
		path, spot = where_()
		testing.expect(t, path == "points.ks" && spot == {1, 4})
		testing.expect(t, go(d, "\"eyes.ks\"", 3))
		path, _ = where_()
		testing.expect_value(t, path, "eyes.ks")
		testing.expect(t, go(d, "$Body", 2) && editor.ed.selected.name == "Body" && editor.ed.tab == .Scene)
		testing.expect(t, !go(d, "print", 1) && !go(d, "# it's", 3) && !go(d, "3 - damage"))
	})
}

// Another name for something, in all the places that say it and in no other.
@(test)
another_name_everywhere :: proc(t: ^testing.T) {
	PLAYER :: `extends Walker2D
signal hurt_by(who)
## The speed: speed in pixels.
@export var speed: float = 100.0
var lives = 3

func hurt(amount: int):
    lives -= amount
    self.lives = max(self.lives, 0)
    hurt_by.emit(self)

func _process(delta):
    var speed_now = speed * 2 # speed
    for lives in 3:
        print(lives, "speed", {"speed": speed})
    Game.tween(self, "speed", 3.0, 1.0)
    Points.total += 1
`
	ENEMY :: `extends Node2D
@ready var player = $"../Player"
var other = null

func _process(delta):
    player.hurt(1)
    $"../Player".speed = 3
    $Sword.speed = 4
    other.lives = 2
    Game.tween(player, "speed", 1.0, 2.0)
    Game.tween($Sword, "speed", 1.0, 2.0)
    Flux.new().go(
        player, # not the "speed" of others
        "speed", 1.0, 2.0)
    var made = Game.instantiate("unit.nscn")
    made.speed = 5

func meet(who):
    who.hurt(2)
    who.speed += 1
    $Sword.hurt(3)
    Game.tween(who, "speed", 1.0, 2.0)
`
	MAIN :: `[Node2D] Main
    [Walker2D] Player
        script = "player.ks"
        speed = 50.0
        lives = 5
    [Node2D] Enemy
        script = "enemy.ks"
        [Node2D] Sword
            script = "sword.ks"
            speed = 2.0
    [unit.nscn] Unit
        speed = 3.0
        $Blade.speed = 9.0
    [room.nscn] Room
`
	FOE :: `extends Node2D
func _ready():
    $"../../Player".speed = 2
    print(Points.total, $"../Table".speed)
`
	with_game(t, proc(t: ^testing.T) {
		open_project({"project.nuvia", "name = \"T\"\nmain_scene = \"main.nscn\"\nautoload.Points = points.ks\n"}, {"main.nscn", MAIN},
			{"room.nscn", "[Node2D] Room\n    [Node2D] Table\n        script = \"sword.ks\"\n    [foe.nscn] Foe\n"}, {"foe.nscn", "[Node2D] Foe\n    script = \"foe.ks\"\n"}, {"foe.ks", FOE}, {"points.ks", "extends Node\nvar total = 0\n"}, {"unit.nscn", "[Walker2D] Unit\n    script = \"player.ks\"\n    [Node2D] Blade\n        script = \"sword.ks\"\n        speed = 7.0\n"},
			{"player.ks", PLAYER}, {"enemy.ks", ENEMY}, {"sword.ks", "extends Node2D\nvar speed = 1.0\nfunc hurt(n):\n    speed = n\n"})
		defer close_project()
		testing.expect(t, editor.open_scene("main.nscn"))
		file :: proc(path: string) -> string { data, _ := engine.read_file(editor.project_path(path), context.temp_allocator); return string(data) }
		at :: proc(path, line, word: string) -> ^editor.Doc { // the cursor is on that word
			editor.open_script(path)
			d := editor.ed.doc
			for l, y in d.lines { if i := strings.index(string(l[:]), line); i >= 0 { editor.cursor_to(d, {y, i + strings.index(line, word)}); return d } }
			return d
		}
		// Changes a text as it is expected to be. The places are written with a mark before the name.
		as :: proc(text, old, new: string, lines: ..string) -> string {
			out := text
			for l in lines {
				now, _ := strings.replace_all(l, old, new, context.temp_allocator)
				out, _ = strings.replace(out, l, now, 1, context.temp_allocator)
			}
			return out
		}

		// the variable of a function is of nobody else
		editor.rename_open(at("player.ks", "print(lives", "lives"))
		testing.expect(t, editor.mn.dlg_op == .Rename_Name && editor.rn.name == "lives")
		testing.expect(t, editor.rename_to("turn"), editor.ed.status)
		one := as(PLAYER, "lives", "turn", "for lives in 3", "print(lives,")
		testing.expect_value(t, file("player.ks"), one)
		testing.expect(t, file("enemy.ks") == ENEMY && file("main.nscn") == MAIN)

		// names that cannot be
		editor.rename_open(at("player.ks", "var speed:", "speed"))
		for bad in ([]string{"", "2fast", "a b", "for", "velocity", "lives", "hurt", "hurt_by"}) { testing.expectf(t, !editor.rename_to(bad), "%s: %s", bad, editor.ed.status) }
		testing.expect(t, !editor.rename_to("speed_now"), "it is a variable of a function that uses speed")
		testing.expect(t, strings.contains(editor.ed.status, "player.ks:15"), editor.ed.status)
		testing.expect(t, file("player.ks") == one && file("enemy.ks") == ENEMY)

		// a variable of the script: what is not known is asked about
		testing.expect(t, editor.rename_to("pace") && editor.mn.ask == .Rename, editor.ed.status)
		testing.expect(t, strings.contains(editor.mn.ask_text, "13 places") && strings.contains(editor.mn.ask_text, "2 more say .speed"), editor.mn.ask_text)
		testing.expect(t, file("player.ks") == one && file("enemy.ks") == ENEMY)
		editor.rename_answered(0)
		one = as(one, "speed", "pace", "## The speed: speed in pixels.", "var speed: float", "= speed * 2", "{\"speed\": speed})", "tween(self, \"speed\"")
		one = as(one, "\"pace\": pace", "\"speed\": pace", "\"pace\": pace") // the key of a dictionary is another thing
		testing.expect_value(t, file("player.ks"), one)
		two := as(ENEMY, "speed", "pace", "$\"../Player\".speed", "tween(player, \"speed\"", "        \"speed\", 1.0, 2.0)", "made.speed = 5")
		testing.expect_value(t, file("enemy.ks"), two)
		testing.expect_value(t, file("foe.ks"), as(FOE, "speed", "pace", "Player\".speed"))
		testing.expect_value(t, file("main.nscn"), as(MAIN, "speed", "pace", "speed = 50.0", "speed = 3.0"))
		testing.expect(t, strings.contains(file("sword.ks"), "var speed = 1.0") && strings.contains(file("unit.nscn"), "speed = 7.0"))
		testing.expect(t, engine.scene_to_string(editor.scene_root(), context.temp_allocator) == file("main.nscn") && !editor.ed.dirty)
		testing.expect(t, editor.doc_text(editor.find_doc("player.ks")) == one && !editor.doc_dirty(editor.find_doc("player.ks")))
		editor.doc_undo(editor.find_doc("player.ks"))
		testing.expect(t, strings.contains(editor.doc_text(editor.find_doc("player.ks")), "var speed: float"))
		editor.doc_redo(editor.find_doc("player.ks"))

		// a function, from where another script calls it; and all of them
		editor.rename_open(at("enemy.ks", "player.hurt(1)", "hurt"))
		testing.expect(t, editor.rn.path == "player.ks" && editor.rn.name == "hurt")
		testing.expect(t, editor.rename_to("damage") && editor.mn.ask == .Rename, editor.ed.status)
		editor.rename_answered(1)
		testing.expect_value(t, file("enemy.ks"), as(two, "hurt", "damage", "player.hurt(1)", "who.hurt(2)"))
		testing.expect_value(t, file("player.ks"), as(one, "hurt(", "damage(", "func hurt("))
		testing.expect(t, strings.contains(file("sword.ks"), "func hurt(n)"))

		// of a script that is one for the whole project
		editor.rename_open(at("foe.ks", "Points.total", "total"))
		testing.expect(t, editor.rn.path == "points.ks" && editor.rename_to("score"), editor.ed.status)
		testing.expect(t, strings.contains(file("points.ks"), "var score = 0") && strings.contains(file("foe.ks"), "print(Points.score, ") && strings.contains(file("player.ks"), "Points.score += 1"))

		// what the engine calls, what is not of a script, and a script with a mistake
		editor.mn.dlg_op = .None
		editor.rename_open(at("player.ks", "func _process", "_process"))
		editor.rename_open(at("player.ks", "float = 100.0", "float"))
		editor.rename_open(at("player.ks", "print(", "print"))
		testing.expect(t, editor.mn.dlg_op == .None)
		editor.rename_open(at("player.ks", "signal hurt_by", "hurt_by"))
		testing.expect(t, engine.write_file_whole(editor.project_path("bad.ks"), transmute([]u8)string("func a():\n    hurt_by(\n")))
		editor.scan_files()
		testing.expect(t, !editor.rename_to("hit") && strings.contains(editor.ed.status, "bad.ks:"), editor.ed.status)
		testing.expect(t, strings.contains(file("player.ks"), "signal hurt_by"))
	})
}

@(test)
what_is_offered :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		defer close_project()
		hero()
		// what is written, what is offered at the beginning of the list, and what is written after choosing the first one
		CASES := [?][3]string{
			{"    spe", "speed", "    speed"},
			{"    hit", "hit", "    hit(|)"},
			{"    get_par", "get_parent", "    get_parent()|"},
			{"    d", "", "    d|"},
			{"    TIT", "título", "    título|"},
			{"    body.tex", "texture", "    body.texture|"},
			{"    body.", "", ""},
			{"    $Body/Eye.tex", "text", "    $Body/Eye.text|"},
			{"    $", "Body \"Health Bar\" Body/Eye", "    $Body|"},
			{"    $He", "\"Health Bar\"", "    $\"Health Bar\"|"},
			{"    $\"He", "Health Bar", "    $\"Health Bar|"},
			{"    $B", "Body Body/Eye", "    $Body|"},
			{"    START.", "x y", "    START.x|"},
			{"    START.norm", "normalized", "    START.normalized()|"},
			{"    Input.is_action_just_pressed(\"ju", "jump", "    Input.is_action_just_pressed(\"jump|"},
			{"    Audio.play(\"", "sounds/hop.ogg", "    Audio.play(\"sounds/hop.ogg|"},
			{"    Game.change_scene('", "main.nscn", "    Game.change_scene('main.nscn|"},
			{"    Game.tween($Body, \"posi", "position", "    Game.tween($Body, \"position|"},
			{"    get_node(\"Body/", "Body/Eye", "    get_node(\"Body/Eye|"},
			{"    Points.t", "total", "    Points.total|"},
			{"    $\"../Eyes\".lo", "look", "    $\"../Eyes\".look(|)"},
			{"    # spe", "", "    # spe|"},
			{"    print(\"spe", "", "    print(\"spe|"},
			{"    var spe", "", "    var spe|"},
			{"    var a: Vec", "Vec2 Vec3", "    var a: Vec2|"},
			{"    var a = Vec", "Vec2 Vec3", "    var a = Vec2(|)"},
			{"func _pro", "_physics_process", "func _physics_process(delta):|"}, // _process is there already
			{"func _phy", "_physics_process", "func _physics_process(delta):|"},
			{"func a(b: Wal", "Walker2D Walker3D", "func a(b: Walker2D|"},
			{"func a(b) -> bo", "bool", "func a(b) -> bool|"},
			{"func a():", "", "func a():|"},
			{"sig", "signal", "signal|"},
			{"@", "export ready", "@export|"},
		}
		for c in CASES {
			d := editor.ed.doc
			editor.cursor_to(d, editor.doc_end(d))
			before := d.done
			editor.edit_start(d)
			editor.doc_insert(d, c[0])
			editor.complete_update(d)
			ac := &editor.ed.ac
			got := make([dynamic]string, context.temp_allocator)
			if ac.open { for it in ac.items { append(&got, it.put != "" && it.put[0] == '"' ? it.put : it.name) } }
			list := strings.join(got[:], " ", context.temp_allocator)
			if c[2] == "" { testing.expectf(t, ac.open && len(ac.items) > 20, "%s: %s", c[0], list) } else {
				testing.expectf(t, c[1] == "" ? !ac.open : ac.open && (list == c[1] || strings.has_prefix(list, strings.concatenate({c[1], " "}, context.temp_allocator))), "%s: %q, and not %q", c[0], list, c[1])
				editor.complete_accept(d)
				line := string(d.lines[d.cy][:])
				is := strings.concatenate({line[:d.cx], "|", line[d.cx:]}, context.temp_allocator)
				want := strings.contains(c[2], "|") ? c[2] : strings.concatenate({c[2], "|"}, context.temp_allocator)
				testing.expectf(t, is == want, "%s: %q, and not %q", c[0], is, want)
			}
			editor.complete_close()
			for d.done > before { editor.doc_undo(d) }
		}
		testing.expect(t, !editor.doc_dirty(editor.ed.doc))
	})
}

@(test)
finding_and_replacing :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		defer close_project()
		d := editor.doc_new("a.ks", "hp = 3\nHP = hp + php\nCamión = camion\n")
		defer editor.doc_free(d)
		f := &editor.ed.find
		count :: proc(d: ^editor.Doc, q: string) -> int { editor.set_buf(editor.ed.find.q[:], &editor.ed.find.ql, q); return len(editor.find_all(d)) }
		testing.expect(t, count(d, "hp") == 4 && count(d, "camion") == 2 && count(d, "xx") == 0 && count(d, "") == 0 && count(d, "= ") == 3)
		f.words = true
		testing.expect(t, count(d, "hp") == 3 && count(d, "=") == 3)
		f.exact = true
		testing.expect(t, count(d, "hp") == 2 && count(d, "camion") == 1)
		count(d, "hp")
		editor.cursor_to(d, {})
		editor.find_next(d);              testing.expect_value(t, editor.cursor(d), Spot{0, 2})
		editor.find_next(d);              testing.expect_value(t, editor.cursor(d), Spot{1, 7})
		editor.find_next(d);              testing.expect_value(t, editor.cursor(d), Spot{0, 2})
		editor.find_next(d, back = true); testing.expect_value(t, editor.cursor(d), Spot{1, 7})
		editor.set_buf(f.r[:], &f.rl, "life")
		editor.replace_one(d)
		says(t, d, "hp = 3\nHP = life + php\nCamión = camion\n")
		testing.expect_value(t, editor.cursor(d), Spot{0, 2})
		f.words, f.exact = false, false
		editor.replace_all(d)
		says(t, d, "life = 3\nlife = life + plife\nCamión = camion\n")
		editor.doc_undo(d)
		says(t, d, "hp = 3\nHP = life + php\nCamión = camion\n")
	})
}
