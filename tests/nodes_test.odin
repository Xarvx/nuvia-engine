package tests

import "core:fmt"
import "core:math"
import "core:os"
import "core:strings"
import "core:testing"
import "../src/engine"
import ks "../src/kscript"

@(private = "file")
new_in :: proc(parent: ^engine.Node, kind: engine.Node_Kind, name: string) -> ^engine.Node {
	n := engine.node_new(kind, name)
	engine.node_add_child(parent, n)
	return n
}

// Writes files in a folder of their own and makes it the project.
project_with :: proc(files: ..[2]string) -> string {
	DIR :: "build/test_project"
	os.remove_all(DIR)
	for f in files {
		path := fmt.tprintf("%s/%s", DIR, f[0])
		os.make_directory_all(path[:strings.last_index_byte(path, '/')])
		_ = os.write_entire_file(path, transmute([]u8)f[1])
	}
	engine.vfs_mount_dir(DIR)
	return DIR
}

// ---------------- properties and methods ----------------

// A script can ask for anything. Nothing may be left with numbers that are not numbers: the physics and the drawing would break.
@(test)
methods_with_huge_numbers :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		for kind in engine.Node_Kind {
			for &m in engine.node_methods() {
				if kind not_in m.kinds || m.host.name == "queue_free" { continue }
				for big in ([]f64{1e300, -3e38, 1e30}) {
					n := new_in(engine.g.root, kind, "N")
					n.on_floor = true
					args := make([dynamic]ks.Value, context.temp_allocator)
					for p in m.host.params {
						#partial switch p.type {
						case .Float: append(&args, big)
						case .Int:   append(&args, i64(clamp(big, -9e18, 9e18)))
						case .Vec2:  append(&args, ks.Vec2{f32(clamp(big, -3e38, 3e38)), 1})
						case .Vec3:  append(&args, ks.Vec3{f32(clamp(big, -3e38, 3e38)), 1, -1e38})
						case .String: append(&args, "x")
						case: append(&args, nil)
						}
					}
					for _ in 0 ..< 4 {
						n.native.vt.call(&engine.g.interp, &n.native, m.host.name, args[:])
						engine.g.interp.failed = false // each one is as if from a script of its own
					}
					rest: f64
					engine.step(1.0 / 60, &rest)
					for &p in engine.PROPS {
						if kind not_in p.kinds { continue }
						good := true
						#partial switch v in engine.prop_get(n, &p) {
						case f64: good = v - v == 0
						case ks.Vec2: good = v - v == {}
						case ks.Vec3: good = v - v == {}
						}
						testing.expectf(t, good, "%v.%s with %v leaves %s = %v", kind, m.host.name, big, p.name, engine.prop_get(n, &p))
					}
					engine.node_destroy(n)
				}
			}
		}
		what_it_said()
		_, got := run_main("var n = Node2D.new()\nn.rotate(1e300)\nprint(\"next\")\nprint(n.rotation)")
		testing.expectf(t, strings.contains(got, "main.ks:3: the numbers are too large for Node2D"), "%s", got)
	})
}

@(test)
every_property_takes_what_it_gives :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		wrong := ks.Value(ks.new_dict())
		for kind in engine.Node_Kind {
			n := new_in(engine.g.root, kind, "N")
			names := make([dynamic]string, context.temp_allocator)
			n.native.vt.names(&n.native, &names)
			for name in names { testing.expect(t, name != "" && (engine.find_prop(kind, name) != nil || engine.find_node_method(kind, name) != nil), name) }
			for &p in engine.PROPS {
				if kind not_in p.kinds { continue }
				where_ := fmt.tprintf("%v.%s", kind, p.name)
				testing.expectf(t, engine.find_prop(kind, p.name) == &p, "%s: two rows with that name", where_)
				v := engine.prop_get(n, &p)
				if .Read in p.flags || p.type == .Signal {
					testing.expect_value(t, engine.prop_set(n, &p, v), ks.READ_ONLY)
					continue
				}
				if kind == .Joystick && p.name == "action" { v = "run" }
				testing.expectf(t, engine.prop_set(n, &p, v) == "", "%s does not take %s", where_, ks.to_string(v))
				testing.expectf(t, ks.values_equal(engine.prop_get(n, &p), v), "%s: %s became %s", where_, ks.to_string(v), ks.to_string(engine.prop_get(n, &p)))

				// what is not for it leaves it as it was
				bad := make([dynamic]ks.Value, context.temp_allocator)
				append(&bad, wrong)
				if p.type != .Bool { append(&bad, ks.Value(true)) }
				if p.type == .Float { append(&bad, ks.Value(math.nan_f64()), ks.Value(math.inf_f64(1))) }
				if p.type == .Vec2 { append(&bad, ks.Value(ks.Vec2{math.nan_f32(), 0})) }
				if p.type == .Vec3 { append(&bad, ks.Value(ks.Vec3{0, math.inf_f32(1), 0})) }
				if p.lo != p.hi && (p.type == .Float || p.type == .Int) {
					low, high := f64(p.lo) - 1, f64(p.hi) + 1
					as := proc(p: ^engine.Prop, x: f64) -> ks.Value { return p.type == .Int ? ks.Value(i64(x)) : ks.Value(x) }
					append(&bad, as(&p, low))
					if p.hi < max(f32) { append(&bad, as(&p, high)) }
					testing.expectf(t, engine.prop_set(n, &p, as(&p, low), true) == "", "%s: what moves by itself stops at the limit", where_)
					v = engine.prop_get(n, &p)
				}
				for b in bad {
					testing.expectf(t, engine.prop_set(n, &p, b) != "", "%s takes %s", where_, ks.to_string(b))
					testing.expectf(t, ks.values_equal(engine.prop_get(n, &p), v), "%s changed with %s", where_, ks.to_string(b))
				}
			}
			for &m in engine.NODE_METHODS { if kind in m.kinds { testing.expectf(t, engine.find_node_method(kind, m.host.name) == &m, "%v.%s(): two rows", kind, m.host.name) } }
		}
	})
}

// Runs `body` as the _ready of a node called Main, and gives what was printed and told.
@(private = "file")
run_main :: proc(body: string, more := "", kind := engine.Node_Kind.Node2D) -> (^engine.Node, string) {
	src, _ := strings.replace_all(body, "\n", "\n    ", context.temp_allocator)
	project_with({"main.ks", fmt.tprintf("func _ready():\n    %s\n%s\n", src, more)})
	if old := engine.node_find_child(engine.g.root, "Main"); old != nil { engine.node_destroy(old) }
	delete_key(&engine.g.interp.scripts, "main.ks")
	n := engine.node_new(kind, "Main")
	if bad := engine.attach_script(n, "main.ks"); bad != "" { return n, bad }
	engine.node_add_child(engine.g.root, n)
	return n, what_it_said()
}

@(test)
what_a_node_says_to_a_script :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		says :: proc(t: ^testing.T, body, want: string, kind := engine.Node_Kind.Node2D, loc := #caller_location) {
			_, got := run_main(body, kind = kind)
			testing.expectf(t, strings.contains(got, want), "%s\n  gives %q\n  and not %q", body, got, want, loc = loc)
		}
		says(t, "position.x += 3\nposition = position * 2\nprint(position, self.name)", "(6, 0) Main\n")
		says(t, "var s = Sprite2D.new(\"Hero\")\nadd_child(s)\ns.modulate = \"#ff8000\"\nprint($Hero.modulate, get_child_count(), s.parent == self, s.get_parent().name)", "[1, 0.5019608, 0, 1] 1 true Main\n")
		says(t, "visible = 3", "main.ks:2: 'visible' of Node2D must be true or false, got 3")
		says(t, "var c = Camera2D.new()\nc.zoom = 0", "'zoom' of Camera2D must be 0.01 or more, got 0")
		says(t, "var b = ColorRect.new()\nb.body = \"solid\"", "'body' of ColorRect must be \"none\", \"static\", \"dynamic\" or \"kinematic\", got \"solid\"")
		says(t, "var b = ColorRect.new()\nb.boddy = 1", "ColorRect has no property 'boddy' (did you mean 'body'?)")
		says(t, "print(self.positoin)", "(did you mean 'position'?)")
		says(t, "var z = Zone2D.new()\nz.jump()", "Zone2D has no")
		says(t, "var w = Walker2D.new()\nw.jump()", "jump(speed: float) -> bool")
		says(t, "var w = Walker2D.new()\nw.jump(\"high\")", "must be")
		says(t, "var w = Walker2D.new()\nprint(w.jump(300))\nw.on_floor = true", "false\n")
		says(t, "var w = Walker2D.new()\nw.on_floor = true", "main.ks:3: 'on_floor' of Walker2D cannot be changed: it is only to be read")
		says(t, "get_node(\"Nobody\").visible = false", "null")
		says(t, "add_child(self)", "'Main' cannot be inside itself")
		says(t, "var a = Node.new(\"A\")\nvar b = Node.new(\"B\")\na.add_child(b)\nb.add_child(a)", "'B' is inside 'A'")
		says(t, "add_child(5)", "add_child(node: Node): 'node' must be a Node, got 5")
		says(t, "remove_child(Node.new(\"Far\"))", "'Far' is not a child of 'Main'")
		says(t, "look_at(Vec2(0, 10))\nprint(round(rotation))\nrotate(-30)\nprint(round(rotation))", "90\n60\n")
		says(t, "look_at(Vec3(0, 0, -5))\nprint(forward)\ntranslate_local(Vec3(0, 0, -2))\nprint(global_position)", "(0, 0, -1)\n(0, 0, -2)\n", .Node3D)
		says(t, "var n = Node.new(\"X\")\nadd_child(n)\nn.queue_free()\nprint(get_child_count(), $X)", "0 null\n")
		says(t, "name = \"a/b\"\nprint(name)", "'/' separates the names of a path")
	})
}

// ---------------- the tree ----------------

@(test)
the_tree_holds_whatever_scripts_do :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		root := engine.g.root
		// children freed, moved and added while their parent is going through them
		_, said := run_main("for i in 6:\n    var c = Node.new(\"C\" + str(i))\n    add_child(c)\nfor c in get_children():\n    if c.name == \"C1\":\n        remove_child(c)\n    elif c.name == \"C3\":\n        $C4.add_child(c)\n    elif c.name == \"C5\":\n        c.queue_free()\nprint(get_child_count(), $C4/C3.name, $C1, $C5)")
		testing.expect_value(t, said, "3 C3 null null\n")

		// a script that changes the tree as it enters and as it leaves
		project_with(
			{"busy.ks", "func _ready():\n    print(\"in\", name)\n    if name == \"Second\":\n        get_parent().remove_child(get_parent().get_node(\"Third\"))\nfunc _exit_tree():\n    print(\"out\", name)\n    if name == \"First\" and get_parent() == null:\n        Game.root.add_child(Node.new(\"Late\"))\n"},
		)
		house := engine.node_new(.Node, "House")
		for name in ([]string{"First", "Second", "Third"}) { c := new_in(house, .Node, name); testing.expect_value(t, engine.attach_script(c, "busy.ks"), "") }
		engine.node_add_child(root, house)
		testing.expect_value(t, what_it_said(), "in First\nin Second\n")
		third := engine.node_find_child(house, "Third")
		testing.expect(t, third == nil && len(house.children) == 2)
		first := house.children[0]
		engine.node_remove_child(house, first)
		engine.node_add_child(house, first) // back again: it was ready already
		testing.expect_value(t, what_it_said(), "out First\n")
		engine.node_destroy(house)
		testing.expect_value(t, what_it_said(), "out Second\nout First\n")
		testing.expect(t, first.freed && first.native.dead && house.children == nil)

		// neither loops nor bottomless trees
		top := engine.node_new(.Node, "Top")
		at := top
		for i in 1 ..< engine.MAX_LEVELS { at = new_in(at, .Node, "L") }
		testing.expect(t, engine.node_add_child(at, engine.node_new(.Node)) != "")
		testing.expect(t, engine.node_add_child(at, top) != "" && top.parent == nil)
		testing.expect(t, engine.node_add_child(root, top) != "", "with the root there would be one too many")
		testing.expect(t, engine.node_add_child(top, root) != "")
		engine.node_destroy(top)
		testing.expect(t, engine.node_add_child(root, top) != "", "it was freed")

		// names
		n := new_in(root, .Node, "A")
		for bad in ([]string{"", "  ", ".", "..", "a/b", "a\nb"}) { testing.expect(t, engine.node_rename(n, bad) != "" && n.name == "A", bad) }
		testing.expect(t, engine.node_rename(n, " Más nodos ") == "" && n.name == "Más nodos")
		twin := new_in(root, .Node, "Más nodos")
		testing.expect(t, engine.node_get(root, "Más nodos") == n && engine.node_get(root, "Más nodos#2") == twin && engine.node_get(root, "Más nodos#3") == nil)
		testing.expect_value(t, engine.node_own_path(root, twin), "Más nodos#2")
		engine.node_unique_name(root, twin)
		testing.expect_value(t, twin.name, "Más nodos2")
	})
}
