package tests

import "core:strings"
import "core:testing"
import ks "../src/kscript"

captured: strings.Builder
last_error: string

capture_print :: proc(msg: string) {
	strings.write_string(&captured, msg)
	strings.write_byte(&captured, '\n')
}
capture_error :: proc(msg: string) { last_error = strings.clone(msg) }

// Compiles `src`, instantiates it, runs `_ready`, returns everything it printed.
run_script :: proc(src: string) -> (out: string, err: string) {
	captured = strings.builder_make()
	last_error = ""
	ks.gc_forget() // what earlier tests made is in memory of theirs
	it: ks.Interp
	ks.interp_init(&it)
	it.max_steps, it.max_garbage = 200_000, 400_000 // the limits work the same, and the tests end sooner
	it.on_print = capture_print
	it.on_error = capture_error
	script, cerr := ks.compile(&it, src, "test.ks")
	if cerr != "" { return "", cerr }
	inst := ks.instantiate(&it, script, nil)
	ks.call_method(&it, inst, "_ready")
	return strings.to_string(captured), last_error
}

expect_out :: proc(t: ^testing.T, src, want: string, loc := #caller_location) {
	out, err := run_script(src)
	testing.expectf(t, err == "", "unexpected error: %s", err, loc = loc)
	testing.expectf(t, out == want, "got %q want %q", out, want, loc = loc)
}

// Each name of a script, and where what it names is declared.
@(test)
names_of_a_script :: proc(t: ^testing.T) {
	src := "extends Node2D\nsignal hit(a)\nvar speed = 3\nvar twice = speed * 2\n\nfunc go(speed: float, n = twice):\n    self.speed = speed + n\n    for i in 3: speed -= i\n    for i in range(4):\n        print(i, Ñu.speed, self.go, self.position)\n    if speed > 1:\n        var twice = twice * 2\n        twice += 1\n    twice = hit\n    $Body.go(go, {speed: \"speed\"})\n"
	context.allocator = context.temp_allocator
	said, err := ks.names_said(src, "a.ks")
	testing.expect_value(t, err, "")
	sb := strings.builder_make()
	for s, i in said {
		testing.expect(t, src[s.at:][:len(s.name)] == s.name && (i == 0 || s.at > said[i - 1].at))
		if i > 0 { strings.write_byte(&sb, ' ') }
		if s.dot { strings.write_byte(&sb, '.') }
		strings.write_string(&sb, s.name)
		if s.of == s.at { strings.write_byte(&sb, '!') } else if s.of >= 0 { line := strings.count(src[:s.of], "\n") + 1; strings.write_byte(&sb, ':'); strings.write_int(&sb, line) }
		if s.set { strings.write_byte(&sb, '=') }
	}
	testing.expect_value(t, strings.to_string(sb), "hit! speed! twice! speed:3 go! speed! n! twice:4 .speed:3= speed:6 n:6 i! speed:6= i:8 i! range print i:9 Ñu .speed .go:6 .position " +
		"speed:6 twice! twice:4 twice:12= twice:4= hit:2 .go go:6 speed:6")
	_, err = ks.names_said("func a():\n    var x = 1\n    var x = 2\n", "a.ks")
	testing.expect(t, strings.contains(err, "a.ks:3") && strings.contains(err, "already declared"), err)
}

@(test) arithmetic :: proc(t: ^testing.T) {
	expect_out(t, "func _ready():\n    print(1 + 2 * 3, 7 / 2, 7 % 3, 2 ** 10, 7.0 / 2)\n", "7 3 1 1024 3.5\n")
}

@(test) strings_and_format :: proc(t: ^testing.T) {
	expect_out(t, "func _ready():\n    print(\"a\" + \"b\", \"%d-%s\" % [3, \"x\"], \"hi\".to_upper())\n", "ab 3-x HI\n")
	expect_out(t, "func _ready():\n    print(\"%d:%02d|%4d|%-4d|%05.1f|%3s|%-3s|%03d|100%%\" % [1, 5, 42, 42, 2.25, \"ñ\", \"b\", -7])\n    print(\"%03d\" % 7)\n", "1:05|  42|42  |002.2|  ñ|b  |-07|100%\n007\n")
}

@(test) control_flow :: proc(t: ^testing.T) {
	src := `func _ready():
    var total = 0
    for i in range(5):
        if i == 3:
            continue
        total += i
    var n = 0
    while true:
        n += 1
        if n >= 4:
            break
    print(total, n)
    match n:
        4:
            print("four")
        _:
            print("other")
`
	expect_out(t, src, "7 4\nfour\n")
}

@(test) functions_types_and_recursion :: proc(t: ^testing.T) {
	src := `func fib(n: int) -> int:
    if n < 2:
        return n
    return fib(n - 1) + fib(n - 2)

func greet(name: String, excl: bool = true):
    print("hi " + name + ("!" if excl else ""))

func _ready():
    print(fib(15))
    greet("ana")
    greet("bo", false)
`
	expect_out(t, src, "610\nhi ana!\nhi bo\n")
}

@(test) members_signals_collections :: proc(t: ^testing.T) {
	src := `signal done(v)
var count: int = 0
var items: Array = [1, 2]
var d = {"a": 1}

func bump(v):
    count += v

func _ready():
    done.connect(self.bump)
    done.emit(5)
    done.emit(2)
    items.append(3)
    d["b"] = 2
    print(count, items, d, len(items), "b" in d)
    var v = Vec2(3, 4)
    v.x += 1
    print(v.x, v)
`
	expect_out(t, src, "7 [1, 2, 3] {\"a\": 1, \"b\": 2} 3 true\n4 (4, 4)\n")
}

@(test) type_errors_are_reported :: proc(t: ^testing.T) {
	_, err := run_script("func _ready():\n    var x: int = \"no\"\n")
	testing.expect(t, strings.contains(err, "cannot assign"), err)
	_, err2 := run_script("func _ready():\n    var x = 1 / 0\n")
	testing.expect(t, strings.contains(err2, "division by zero"), err2)
	_, err3 := run_script("func _ready():\n    while true:\n        pass\n")
	testing.expect(t, strings.contains(err3, "goes on without end"), err3)
}

@(test) syntax_errors_have_line_numbers :: proc(t: ^testing.T) {
	_, err := run_script("func _ready():\n    var = 3\n")
	testing.expect(t, strings.contains(err, "test.ks:2"), err)
}

@(test) stack_overflow_is_caught :: proc(t: ^testing.T) {
	_, err := run_script("func f():\n    f()\nfunc _ready():\n    f()\n")
	testing.expect(t, strings.contains(err, "stack overflow"), err)
}

// ---------------- garbage collector ----------------

// The engine keeps instances alive through the node tree; here the test instance is the only root.
gc_test_inst: ^ks.Instance

// Fresh interpreter + instance of `src` with a clean GC. Objects created by earlier tests are simply
// forgotten (not freed): the test runner gives every test its own allocator, so freeing them here would
// release memory through the wrong one.
gc_setup :: proc(src: string) -> (it: ^ks.Interp, inst: ^ks.Instance) {
	captured = strings.builder_make()
	last_error = ""
	ks.gc_forget()
	it = new(ks.Interp)
	ks.interp_init(it)
	it.on_print = capture_print
	it.on_error = capture_error
	script, cerr := ks.compile(it, src, "gc_test.ks")
	if cerr != "" { return nil, nil }
	inst = ks.instantiate(it, script, nil)
	gc_test_inst = inst
	it.gc_roots = proc() { ks.gc_mark_value(gc_test_inst) }
	ks.call_method(it, inst, "_ready")
	return
}

@(test) gc_frees_garbage_keeps_live_data :: proc(t: ^testing.T) {
	src := `var keep = [1, "ab" + str(2), {"k": [3, "zz" + "y"]}]
signal hit

func _ready():
    hit.connect(self.on_hit)

func on_hit():
    print("hit", keep[1])

func churn():
    for i in range(500):
        var a = [i, str(i) + "x", {"n": str(i)}]
        var s = "p" + str(i) + "q"

func cycles():
    var a = []
    a.append(a)
    var d = {}
    d["self"] = d

func fire():
    hit.emit()

func read():
    print(keep[1], keep[2]["k"][1], keep[0])
`
	it, inst := gc_setup(src)
	testing.expect(t, inst != nil, "script failed to compile")
	ks.gc_collect(it)
	baseline := ks.gc_object_count()

	ks.call_method(it, inst, "churn")
	ks.call_method(it, inst, "cycles")
	testing.expectf(t, ks.gc_object_count() > baseline + 1000, "garbage not tracked: %d vs %d", ks.gc_object_count(), baseline)

	freed := ks.gc_collect(it)
	testing.expect(t, freed > 1000, "collection freed too little")
	testing.expectf(t, ks.gc_object_count() == baseline, "live objects after collect: %d, want %d", ks.gc_object_count(), baseline)

	// reused memory must not corrupt live data: churn again (overwrites freed blocks), collect, then read
	for _ in 0 ..< 3 {
		ks.call_method(it, inst, "churn")
		ks.gc_collect(it)
	}
	ks.call_method(it, inst, "read")
	ks.call_method(it, inst, "fire") // signal -> Callable -> Instance survived
	testing.expectf(t, last_error == "", "error: %s", last_error)
	testing.expectf(t, strings.to_string(captured) == "ab2 zzy 1\nhit ab2\n", "got %q", strings.to_string(captured))
}

// What a game does: the garbage of a frame is freed in the next ones, while the scripts go on making things in the place it leaves.
@(test) gc_frees_little_by_little :: proc(t: ^testing.T) {
	it, inst := gc_setup(`
var keep = {}
var list = []

func _ready():
    pass

func frame(i: int, much: int):
    for k in much:
        var a = [str(i) + ":" + str(k), {"k": [i, k]}]
        if k == 0:
            keep["n" + str(i % 50)] = a
            list.append("x" + str(i))
    if len(list) > 40:
        list.remove_at(0)

func wrong(last: int) -> int:
    var bad = 0
    for i in range(last - 49, last + 1):
        var a = keep["n" + str(i % 50)]
        if a[0] != str(i) + ":0" or a[1]["k"] != [i, 0]:
            bad += 1
    for i in 40:
        if list[i] != "x" + str(last - 39 + i):
            bad += 1
    return bad
`)
	testing.expect(t, inst != nil, last_error)
	ks.gc_collect(it)
	marks, most, busy := 0, 0, 0
	was := ks.gc.sweep.on
	for i in 0 ..< 1500 {
		ks.call_method(it, inst, "frame", i64(i), i64(i % 300 == 299 ? 9000 : 60)) // now and then there is so much that the last one has not ended
		before := ks.gc.freed_total
		on := ks.gc.sweep.on
		over := ks.gc_step(it)
		if ks.gc.sweep.on && (!on || over) { marks += 1 } else { most = max(most, ks.gc.freed_total - before) }
		busy += int(ks.gc.sweep.on)
		if i % 100 == 99 {
			bad, _ := ks.call_method(it, inst, "wrong", i64(i))
			testing.expectf(t, bad == ks.Value(i64(0)), "%v are not what they were", bad)
		}
		free_all(context.temp_allocator)
	}
	testing.expect_value(t, last_error, "")
	testing.expect(t, !was && marks > 5 && busy > marks * 5, "it is not little by little")
	testing.expectf(t, most <= ks.gc.sweep.pace * 8, "%d in one frame", most)

	// a whole one in the middle of another
	for !ks.gc.sweep.on { ks.call_method(it, inst, "frame", i64(1499), i64(500)); ks.gc_step(it) }
	ks.gc_step(it)
	ks.gc_collect(it)
	testing.expect(t, !ks.gc.sweep.on)
	alive := ks.gc_object_count()
	testing.expectf(t, alive > 240 && alive < 400, "%d alive", alive)
	ks.gc_collect(it)
	testing.expect_value(t, ks.gc_object_count(), alive)

	// asked for by a script: all of it, when the frame ends
	ks.call_method(it, inst, "frame", i64(1499), i64(3000))
	ks.gc_request()
	testing.expect(t, ks.gc_step(it) && !ks.gc.sweep.on)
	testing.expect_value(t, ks.gc_object_count(), alive)
}

@(test) gc_skips_unsafe_points :: proc(t: ^testing.T) {
	it, _ := gc_setup("func _ready():\n    pass\n")
	it.depth = 1 // pretend a script call is in flight
	testing.expect(t, ks.gc_collect(it) == 0, "must not collect while a script is running")
	it.depth = 0
}

finalized: int

@(test) gc_finalizes_unreachable_natives :: proc(t: ^testing.T) {
	it, _ := gc_setup("var held = null\nfunc _ready():\n    pass\n")
	fin :: proc(n: ^ks.Native) { finalized += 1; free(n) }
	finalized = 0
	keep := new(ks.Native)
	drop1, drop2 := new(ks.Native), new(ks.Native)
	for n in ([]^ks.Native{keep, drop1, drop2}) { ks.gc_track_native(n, fin, 64) }
	ks.field_of(gc_test_inst, "held")^ = keep // reachable through the instance
	ks.gc_collect(it)
	testing.expectf(t, finalized == 2, "finalized %d, want 2", finalized)
	ks.field_of(gc_test_inst, "held")^ = nil
	ks.gc_collect(it)
	testing.expectf(t, finalized == 3, "finalized %d, want 3 after dropping the last reference", finalized)
}

@(test) eval_expression_detaches_from_ast :: proc(t: ^testing.T) {
	it, _ := gc_setup("func _ready():\n    pass\n")
	v, err := ks.eval_expression(it, `["ab", {"k": "cd"}]`)
	free_all(context.temp_allocator) // the temporary AST/tokens are gone: the value must still be valid
	arr, ok := v.(^ks.Array)
	testing.expectf(t, err == "" && ok, "eval failed: %s", err)
	if ok {
		d := arr.items[1].(^ks.Dict)
		testing.expect(t, arr.items[0].(string) == "ab" && d.items["k"].(string) == "cd", "value corrupted after AST release")
	}
}

@(test) vec3_basics :: proc(t: ^testing.T) {
	expect_out(t, "func _ready():\n    var a = Vec3(1, 2, 3)\n    var b = Vec3(0, 1, 0)\n    a.z = 5\n    print(a + b, a * 2, a.x, a[2], b.cross(Vec3(1, 0, 0)), Vec3(3, 4, 0).length(), typeof(a))\n    var c: Vec3 = Vec3()\n    print(c == Vec3(0, 0, 0), lerp(Vec3(0, 0, 0), Vec3(2, 4, 6), 0.5))\n",
		"(1, 3, 5) (2, 4, 10) 1 5 (0, 0, -1) 5 Vec3\ntrue (1, 2, 3)\n")
}

// ---------------- annotations (@ready / @export) and $Path ----------------

@(test) ready_var_runs_after_instantiate :: proc(t: ^testing.T) {
	captured = strings.builder_make()
	it: ks.Interp
	ks.interp_init(&it)
	it.on_print = capture_print
	it.on_error = capture_error
	src := "var a = 1\n@ready var b = a + 1\n@ready var c: int = b * 10\n\nfunc _ready():\n    print(a, b, c)\n"
	script, cerr := ks.compile(&it, src, "ready.ks")
	testing.expect(t, cerr == "", cerr)
	inst := ks.instantiate(&it, script, nil)
	ks.run_ready_vars(&it, inst)
	ks.call_method(&it, inst, "_ready")
	testing.expectf(t, strings.to_string(captured) == "1 2 20\n", "got %q", strings.to_string(captured))
}

@(test) export_var_can_be_overridden :: proc(t: ^testing.T) {
	captured = strings.builder_make()
	it: ks.Interp
	ks.interp_init(&it)
	it.on_print = capture_print
	it.on_error = capture_error
	src := "@export var speed: float = 2.0\nvar other = 1\n\nfunc _ready():\n    print(speed)\n"
	script, cerr := ks.compile(&it, src, "export.ks")
	testing.expect(t, cerr == "", cerr)
	tn, is_export := ks.export_type(script, "speed")
	testing.expect(t, is_export && tn == "float", "speed should be an exported float")
	_, other := ks.export_type(script, "other")
	testing.expect(t, !other, "other is not exported")
	inst := ks.instantiate(&it, script, nil)
	msg, ok := ks.set_export(&it, inst, "speed", i64(7)) // int promotes to float
	testing.expect(t, ok && msg == "", msg)
	_, bad := ks.set_export(&it, inst, "nope", i64(1))
	testing.expect(t, !bad, "unknown export must be refused")
	ks.call_method(&it, inst, "_ready")
	testing.expectf(t, strings.to_string(captured) == "7\n", "got %q", strings.to_string(captured))
}

@(test) unknown_annotation_is_an_error :: proc(t: ^testing.T) {
	it: ks.Interp
	ks.interp_init(&it)
	_, cerr := ks.compile(&it, "@onready var x = 1\n", "bad.ks")
	testing.expect(t, strings.contains(cerr, "unknown annotation"), cerr)
}

@(test) node_path_shorthand_compiles :: proc(t: ^testing.T) {
	it: ks.Interp
	ks.interp_init(&it)
	src := "@ready var a = $Player\n@ready var b = $Player/Sprite\n@ready var c = $\"My Node\"\n@ready var d = $../Sibling\nvar x = 6 / 2\n"
	_, cerr := ks.compile(&it, src, "path.ks")
	testing.expect(t, cerr == "", cerr)
}

@(test) errors_say_file_and_line :: proc(t: ^testing.T) {
	_, err := run_script("func _ready():\n    var a = 1\n    a.nope()\n")
	testing.expectf(t, strings.contains(err, ".ks:3: "), "got %q", err)
}

@(test) numbers_are_shown_for_people :: proc(t: ^testing.T) {
	expect_out(t, in_ready("print(1000000.0, 123456789.5, 1e10, 0.1 + 0.2, 1 / 3.0, -0.0, 2.50)"), "1000000 123456789.5 10000000000 0.30000000000000004 0.3333333333333333 0 2.5\n")
	expect_out(t, in_ready("var v = Vec2(0.1, -45.1)\nprint(v, v.x, v.y, Vec3(1000000, 0.001, 0))"), "(0.1, -45.1) 0.1 -45.1 (1000000, 0.001, 0)\n")
	expect_out(t, in_ready("print(1e15, 1e-5, float(true), int(true))"), "1e+15 1e-05 1 1\n")
	expect_err(t, in_ready("var v = Vec2(true, 0)"), "number")
}
