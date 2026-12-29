package tests

import "core:fmt"
import "core:strings"
import "core:testing"
import ks "../src/kscript"

// What the language does at its edges: odd files, impossible sums, lists that contain themselves, scripts that never end.
// None of it may stop the game, and every mistake must say what is wrong and where.

// `code` as the body of _ready; `top` goes before it.
in_ready :: proc(code: string, top := "") -> string {
	inside, _ := strings.replace_all(code, "\n", "\n    ", context.temp_allocator)
	return strings.concatenate({top, "\nfunc _ready():\n    ", inside, "\n"}, context.temp_allocator)
}

expect_err :: proc(t: ^testing.T, src, want: string, loc := #caller_location) {
	_, err := run_script(src)
	testing.expectf(t, strings.contains(err, want), "got %q, want something with %q", err, want, loc = loc)
}

Case :: struct { code, want: string }

@(test) sums_at_the_edges :: proc(t: ^testing.T) {
	cases := []Case {
		{"print(-7 % 3, -7.0 % 3, 7 % -3, 5.5 % 2)", "2 2 -2 1.5"},
		{"print(-9223372036854775807 - 1, (-9223372036854775807 - 1) / -1 != 0, (-9223372036854775807 - 1) % -1)", "-9223372036854775808 true 0"},
		{"print(2 ** 10, 2 ** -1, 2 ** 3 ** 2, -2 ** 2, 2.0 ** 0.5 > 1.41, 3 ** 4000000000 != 5)", "1024 0.5 512 -4 true true"},
		{"print(0xFF, 0b1010, 1_000_000, 0xFF_FF, .5, 2e3)", "255 10 1000000 65535 0.5 2000"},
		{"print(9007199254740993 == 9007199254740992, 1 == 1.0)", "false true"},
		{"print(int(\" 42 \"), int(\"2.9\"), int(\"x\"), float(\"1.5\"), int(true), int(-2.7))", "42 2 null 1.5 1 -2"},
		{"print(wrap(370, 0, 360), wrap(-1, 0, 4), wrap(-0.5, 0, 1), snap(7, 5), snap(0.26, 0.25), snap(Vec2(7, 12), 10))", "10 3 0.5 5 0.25 (10, 10)"},
		{"print(toward(0, 10, 3), toward(9, 10, 3), toward(1.0, 0, 0.25), toward(Vec2(0, 0), Vec2(3, 4), 2.5), remap(5, 0, 10, 100, 200))", "3 10 0.75 (1.5, 2) 150"},
		{"print(min(3, 1, 2), max([4, 9, 2]), clamp(15, 0, 10), clamp(-1.5, 0, 10), sign(-3), sign(2.5), abs(-4), abs(Vec2(-1, 2)))", "1 9 10 0 -1 1 4 (1, 2)"},
		{"print(lerp([0, 0, 0, 1], [1, 0.5, 0, 1], 0.5), acos(1.0000001), Vec2(3, 4).limit(2.5))", "[0.5, 0.25, 0, 1] 0 (1.5, 2)"},
		{"seed(7)\nvar a = randf()\nseed(7)\nprint(a == randf(), randi_range(3, 3), randi_range(5, 1) in [1, 2, 3, 4, 5])", "true 3 true"},
	}
	for c in cases { expect_out(t, in_ready(c.code), strings.concatenate({c.want, "\n"}, context.temp_allocator)) }
	expect_err(t, in_ready("var a = 1.0 / 0"), "test.ks:3: division by zero")
	expect_err(t, in_ready("print(5 % 0.0)"), "division by zero")
	expect_err(t, in_ready("print(Vec2(1, 1) / 0)"), "division by zero")
	expect_err(t, in_ready("print(sqrt(-1))"), "sqrt() of a negative number")
	expect_err(t, in_ready("print((-8) ** 0.5)"), "has no result")
	expect_err(t, "var a = 99999999999999999999", "too big for an int")
	expect_err(t, "var a = 12abc", "names cannot start with a digit")
	expect_err(t, "var a = 0xZZ", "is not a number")
	expect_err(t, in_ready("print(int(INF))"), "does not fit in an int")
}

@(test) texts_are_made_of_characters :: proc(t: ^testing.T) {
	cases := []Case {
		{"var w = \"niño\"\nprint(len(w), w.length(), w[2], w[-1], w.find(\"o\"), w.substr(1, 2), w.substr(-2), w.to_upper())", "4 4 ñ o 3 iñ ño NIÑO"},
		{"for c in \"añ€\":\n    print(c)", "a\nñ\n€"},
		{"print(\"\\u00e1\\t|\", 'it\\'s', \"a\\\\b\")", "á\t| it's a\\b"},
		{"print(\"a b  c\".split(), \"a,b\".split(\",\"), \"x\".split(\"\"), \"abcabc\".find(\"c\", 3), \"ab\" < \"b\")", "[\"a\", \"b\", \"c\"] [\"a\", \"b\"] [\"x\"] 5 true"},
		{"print(\"%s\" % 5, \"%x\" % 255, \"%5s|\" % \"ñ\", \"%d%%\" % 50, \"%.1f\" % 2)", "5 ff     ñ| 50% 2.0"},
	}
	for c in cases { expect_out(t, in_ready(c.code), strings.concatenate({c.want, "\n"}, context.temp_allocator)) }
	expect_err(t, in_ready("print(\"%d and %d\" % 1)"), "it has 2 place(s) for values and got 1")
	expect_err(t, in_ready("print(\"%5\" % 1)"), "lonely '%'")
	expect_err(t, in_ready("print(\"%d\" % \"x\")"), "%d needs a number, got String")
	expect_err(t, in_ready("print(\"%02d\" % true)"), "%d needs a number, got bool") // nothing was written to put the zeros before: it closed the game
	expect_err(t, in_ready("print(\"%06.2f|\" % [null])"), "%f needs a number, got null")
	expect_err(t, in_ready("print(\"a%05\" % 1)"), "it ends with a lonely '%'")
	expect_err(t, in_ready("print(\"%05q\" % 1)"), "there is no '%q'")
	expect_err(t, in_ready("print(\"%05d and %05d\" % 1)"), "it has 2 place(s) for values and got 1")
	expect_err(t, in_ready("print(\"a\" + 1)"), "cannot use '+' with String and int (str() makes a text of anything)")
	expect_err(t, in_ready("var s = \"x\"\nwhile true:\n    s = s + s"), "too ")
	expect_err(t, in_ready("print(\"ab\" * 99999999999)"), "too long")
	expect_err(t, "var a = \"abc", "this text is never closed")
	expect_err(t, "var a = “abc”", "write plain")
}

@(test) lists_and_dictionaries :: proc(t: ^testing.T) {
	cases := []Case {
		{"var a = []\na.append(a)\nprint(a, [a] == [a])", "[[...]] true"},
		{"var d = {}\nd[\"me\"] = d\nprint(d)", "{\"me\": {...}}"},
		{"print({\"a\": [1, 2]} == {\"a\": [1, 2]}, {\"a\": 1} == {\"b\": 1}, [1, 2] == [1, 2.0])", "true false true"},
		{"var a = [3, 1, 2]\na.sort()\nprint(a, [\"b\", \"a\"].sum(), a.sum(), a.slice(1), a.slice(-2, -1), [1, 1, 2].count(1), a.find(9))", "[1, 2, 3] ba 6 [2, 3] [2] 2 -1"},
		{"var l = [{\"n\": \"b\", \"v\": 2}, {\"n\": \"a\", \"v\": 9}]\nl.sort_by(\"n\")\nprint(l[0].n)\nl.sort_by(self.worth)\nprint(l[0].n)", "a\nb"},
		{"var d = {\"a\": 1, \"b\": 2, \"c\": 3}\nfor k in d:\n    d.erase(k)\nprint(d, d.size())", "{} 0"},
		{"var a = [1, 2, 3]\na[-1] = 9\na.insert(0, 7)\nprint(a, a.remove_at(-1), a.pop_front(), a)", "[1, 2] 9 7 [1, 2]"},
		{"print(2 not in [1, 2], 5 not in [1, 2], not 5 in [1, 2], \"a\" in {\"a\": 0}, \"ell\" in \"hello\")", "false true true true true"},
		{"var d = {\"x\": 1}\nd.x += 4\nd[\"y\"] = 2\nd.y *= 3\nprint(d.x, d.y, d.get(\"z\", 0))", "5 6 0"},
	}
	for c in cases { expect_out(t, in_ready(c.code, "func worth(e):\n    return e.v"), strings.concatenate({c.want, "\n"}, context.temp_allocator)) }
	expect_err(t, in_ready("print([1, 2][5])"), "array index 5 out of range (size 2)")
	expect_err(t, in_ready("var a = [1]\na.remove_at(4)"), "it only has 1 element(s)")
	expect_err(t, in_ready("var a = [1, \"x\"]\na.sort()"), "can be put in order")
	expect_err(t, in_ready("var d = {\"a\": 1}\nprint(d[\"b\"])"), "key 'b' not found")
	expect_err(t, in_ready("var a = [1]\na.append()"), "append() takes 1 or more arguments, got 0")
	expect_err(t, in_ready("print(len(5))"), "len() needs a list")
	expect_err(t, in_ready("print(sin(\"x\"))"), "sin() needs a number, got String")
	expect_err(t, in_ready("var a = [1, 2]\nwhile true:\n    a = a + a"), "too ")
	expect_err(t, in_ready("print(range(0, 9000000000000000000))"), "too much for a list")
}

@(test) grammar_details :: proc(t: ^testing.T) {
	cases := []Case {
		{"var x = 5\nprint(1 < x < 10, 1 < x < 3, 0 <= x <= 5 != 3, x == 5 == 5)", "true false true true"},
		{"for n in [1, 3, 7]:\n    match n:\n        1, 2, 3:\n            print(\"few\")\n        _:\n            print(\"many\")", "few\nfew\nmany"},
		{"var total = 1 + \\\n    2 + \\\n    3\nprint(total, (1 +\n  2))", "6 3"},
		{"for i in range(3, 0, -1):\n    print(i)\nfor i in range(9223372036854775806, 9223372036854775807):\n    print(i)", "3\n2\n1\n9223372036854775806"},
		{"var x = 1\nif true:\n    var x = 2\n    print(x)\nprint(x)", "2\n1"},
		{"print(1 if false else 2 if false else 3, not false and true, - - 3)", "3 true 3"},
	}
	for c in cases {
		expect_out(t, in_ready(c.code), strings.concatenate({c.want, "\n"}, context.temp_allocator))
		dos, _ := strings.replace_all(in_ready(c.code), "\n", "\r\n", context.temp_allocator) // the same file saved by a Windows editor
		expect_out(t, strings.concatenate({"\uFEFF", dos}, context.temp_allocator), strings.concatenate({c.want, "\n"}, context.temp_allocator))
	}
	// an index with effects is worked out once
	expect_out(t, in_ready("list[next()] += 5\nlist[next()].x = 3\nprint(list, n)", "var n = 0\nvar list = [1, Vec2(1, 1)]\nfunc next():\n    n += 1\n    return n - 1"), "[6, (3, 1)] 2\n")
}

@(test) mistakes_found_before_running :: proc(t: ^testing.T) {
	cases := []Case {
		{"var a = 1\nvar a = 2", "test.ks:2: 'a' is already declared in line 1"},
		{"func f():\n    pass\nfunc f():\n    pass", "test.ks:3: the function 'f' is already written in line 1"},
		{"signal hit\nvar hit = 1", "test.ks:2: 'hit' is already declared in line 1"},
		{"func f(a, a):\n    pass", "'a' is already declared here"},
		{"func f(a = 1, b):\n    pass", "go last"},
		{"func f():\n    var a = 1\n    var a = 2", "test.ks:3: 'a' is already declared here, in line 2"},
		{"const A = 1\nfunc f():\n    A = 2", "test.ks:3: cannot assign to constant 'A'"},
		{"const A = 1\nfunc f():\n    self.A += 2", "cannot assign to constant 'A'"},
		{"func f():\n    const B = 1\n    B = 2", "cannot assign to constant 'B'"},
		{"func f():\n    f = 2", "it is a function"},
		{"func f():\n    1 = 2", "on the left of '='"},
		{"func f():\n    break", "test.ks:2: 'break' only makes sense inside a loop"},
		{"func f():\n    if true:\n        continue", "'continue' only makes sense inside a loop"},
		{"func f(a, b = 1):\n    pass\nfunc g():\n    f()", "test.ks:4: missing argument 'a' in call to 'f' (it takes 1 to 2 arguments, got 0)"},
		{"func f():\n    pass\nfunc g():\n    self.f(1, 2)", "test.ks:4: 'f' takes no arguments, got 2"},
		{"var a = b + 1\nvar b = 2", "test.ks:1: 'b' has no value yet: it is declared later, in line 2"},
		{"@ready var b = 2\nvar a = b", "is @ready"},
		{"func f():\n    print((1 + 2]", "this ']' cannot close the '(' of line 2"},
		{"func f():\n    print((1 + 2\n    var x = 3", "test.ks:2: this '(' is never closed"},
		{"func f():\n    if a = 1:\n        pass", "expected ':', found '='"},
		{"func f():\n    if a && b:\n        pass", "write 'and'"},
		{"func f():\n    if a:\n        pass\n    else if b:\n        pass", "write 'elif'"},
		{"def f():\n    pass", "functions are written: func name(a, b):"},
		{"print(1)", "'print' cannot be here"},
		{"func f():\n    var x = 1 +", "expected a value, found the end of the line"},
		{"func f():\n   var x = 1\n     var y = 2", "inconsistent indentation"},
		{"var x: int 5", "expected the end of the line, found a number"},
	}
	for c in cases { expect_err(t, c.code, c.want) }
	expect_err(t, strings.concatenate({"var a = ", strings.repeat("(", 5000), "1", strings.repeat(")", 5000)}), "inside one another")
	expect_err(t, strings.concatenate({"var a = ", strings.repeat("not ", 5000), "1"}), "inside one another")
	expect_err(t, strings.concatenate({"var a = 1", strings.repeat(" + 1", 5000)}), "too long")
	expect_err(t, strings.concatenate({"var a = b", strings.repeat(".c", 5000)}), "too long")
}

@(test) scripts_that_never_end :: proc(t: ^testing.T) {
	expect_out(t, in_ready("print(down(150))", "func down(n):\n    return 0 if n == 0 else 1 + down(n - 1)"), "150\n") // deep, but it ends
	expect_err(t, in_ready("a()", "func a():\n    b()\nfunc b():\n    a()"), "stack overflow in")
	expect_err(t, in_ready("twice(60)", "func twice(n):\n    if n > 0:\n        twice(n - 1)\n        twice(n - 1)"), "goes on without end") // 2^60 calls
	expect_err(t, in_ready("s.connect(self.again)\ns.emit()", "signal s\nfunc again():\n    s.emit()\n    s.emit()"), "stack overflow")
	expect_err(t, in_ready("while true:\n    var a = \"x\" * 1000"), "too many things made at once")
}

@(test) calls_and_types :: proc(t: ^testing.T) {
	expect_err(t, in_ready("var n = f()\nprint(n)", "func f() -> int:\n    return \"x\""), "'f' must return int, got String")
	expect_err(t, in_ready("var n = f()", "func f() -> int:\n    pass"), "ended without a 'return'")
	expect_err(t, in_ready("f(\"x\")", "func f(a: int):\n    pass"), "argument 'a' of 'f' must be int, got String")
	expect_out(t, in_ready("var x: float = 3\nvar y: float\nvar l: Array\nl.append(1)\nprint(x / 2, y, l, f(2))", "func f(a: float) -> float:\n    return a"), "1.5 0 [1] 2\n")
	expect_out(t, in_ready("var f = self.add\nprint(f(1, 2), {\"go\": f}.go(3, 4), [f][0](5, 6))", "func add(a, b):\n    return a + b"), "3 7 11\n")
	expect_err(t, in_ready("go(1)"), "there is no function 'go'")
	expect_err(t, in_ready("var x = 5\nx()"), "int is not callable")
	expect_err(t, in_ready("var x = null\nx.go()"), "cannot call 'go' of null")
	expect_err(t, in_ready("outer()", "func outer():\n    inner()\nfunc inner():\n    var x = [1][3]"), "called from test.ks:2, in outer()")
}

@(test) signals_connect_and_disconnect :: proc(t: ^testing.T) {
	src := in_ready("s.connect(self.a)\ns.connect(self.a)\ns.connect(self.b)\ns.emit(1)\ns.disconnect(self.a)\nprint(s.is_connected(self.a), s.is_connected(self.b))\ns.emit(2)",
		"signal s(n)\nfunc a(n):\n    print(\"a\", n)\nfunc b():\n    print(\"b\")")
	expect_out(t, src, "a 1\nb\nfalse true\nb\n") // connected twice = once; and a listener can leave out the arguments it does not use
	// one that fails does not stop the others
	out, err := run_script(in_ready("s.connect(self.bad)\ns.connect(self.good)\ns.emit()\nprint(\"after\")", "signal s\nfunc bad():\n    print(1 / 0)\nfunc good():\n    print(\"good\")"))
	testing.expect_value(t, out, "good\nafter\n")
	testing.expect(t, strings.contains(err, "division by zero"), err)
	expect_err(t, in_ready("s.connect(5)", "signal s"), "connect() needs a function without parentheses")
}

errors_seen: int

@(test) the_same_error_is_shown_once :: proc(t: ^testing.T) {
	it, inst := gc_setup("func a():\n    print(1 / 0)\nfunc b():\n    print([][0])\nfunc _ready():\n    pass\n")
	it.on_error = proc(msg: string) { errors_seen += 1 }
	errors_seen = 0
	for _ in 0 ..< 99 { ks.call_method(it, inst, "a"); ks.call_method(it, inst, "b") }
	testing.expect_value(t, errors_seen, 2)
	ks.call_method(it, inst, "a") // number 100: it is still happening
	testing.expect_value(t, errors_seen, 3)
	testing.expect(t, !it.failed && it.error == "" && it.depth == 0 && it.top == 0 && len(it.frames) == 0, "the interpreter must be clean after an error")
}

@(test) reload_keeps_what_the_game_had :: proc(t: ^testing.T) {
	it, inst := gc_setup("signal hit\nconst SPEED = 1\nvar hp = 10\nvar old = 5\nvar kind: int = 3\nfunc _ready():\n    hp = 4\n    hit.connect(self.on_hit)\nfunc on_hit():\n    print(\"old\")\nfunc show():\n    print(hp)\n")
	script, err := ks.compile(it, "signal hit\nvar added = 7\nconst SPEED = 2\nvar kind: String = \"x\"\nvar hp = 10\nfunc _ready():\n    pass\nfunc on_hit():\n    print(\"new\")\nfunc show():\n    print(hp, added, SPEED, kind)\n    hit.emit()\n", "gc_test.ks")
	testing.expect_value(t, err, "")
	ks.hot_swap(it, inst, script)
	strings.builder_reset(&captured)
	ks.call_method(it, inst, "show")
	testing.expect_value(t, strings.to_string(captured), "4 7 2 x\nnew\n")
	same, _ := ks.compile(it, "var a = 1\n", "again.ks")
	again, _ := ks.compile(it, "var a = 1\n", "again.ks")
	testing.expect(t, same == again, "a file that did not change is not read again")
}

@(test) a_freed_node_is_like_null :: proc(t: ^testing.T) {
	it, inst := gc_setup("var node = null\nvar other = null\nsignal s\nfunc _ready():\n    pass\nfunc look():\n    print(node == null, bool(node), other == node, node)\nfunc use():\n    print(node.position)\nfunc call():\n    node.jump()\nfunc change():\n    node.position = 1\n")
	vt := ks.Native_VTable{
		get  = proc(n: ^ks.Native, name: string) -> (ks.Value, bool) { return name == "name" ? "Bob" : 5, name == "name" || name == "position" },
		set  = proc(n: ^ks.Native, name: string, v: ks.Value) -> (bool, string) { return name == "position", "" },
		call = proc(it: ^ks.Interp, n: ^ks.Native, name: string, args: []ks.Value) -> (ks.Value, bool) { return 1, name == "jump" },
	}
	n := ks.Native{class_name = "Sprite2D", vt = &vt}
	ks.field_of(inst, "node")^ = &n
	ks.field_of(inst, "other")^ = &n
	for name in ([]string{"look", "use", "call", "change"}) { ks.call_method(it, inst, name) }
	testing.expect_value(t, strings.to_string(captured), "false true true <Sprite2D Bob>\n5\n")
	testing.expect_value(t, last_error, "")
	n.dead = true
	strings.builder_reset(&captured)
	ks.call_method(it, inst, "look")
	testing.expect_value(t, strings.to_string(captured), "true false true <freed Sprite2D>\n")
	for name in ([]string{"use", "call", "change"}) {
		last_error = ""
		ks.call_method(it, inst, name)
		testing.expect(t, strings.contains(last_error, "this Sprite2D was freed"), last_error)
	}
}

@(test) nodes_with_the_name_of_a_function :: proc(t: ^testing.T) { // a lamp has a property called range
	it, inst := gc_setup("func _ready():\n    pass\nfunc go():\n    for i in range(2):\n        print(i, range)\n    print(range(3))\n")
	vt := ks.Native_VTable{get = proc(n: ^ks.Native, name: string) -> (ks.Value, bool) { return 40, name == "range" }}
	n := ks.Native{class_name = "Lamp3D", vt = &vt, instance = inst}
	inst.owner = &n
	ks.call_method(it, inst, "go")
	testing.expect_value(t, strings.to_string(captured), "0 40\n1 40\n[0, 1, 2]\n")
	testing.expect_value(t, last_error, "")
}

@(test) gc_follows_long_chains :: proc(t: ^testing.T) {
	it, inst := gc_setup("var chain = null\nfunc _ready():\n    for i in range(200000):\n        chain = [chain]\nfunc drop():\n    chain = null\n")
	ks.gc_collect(it)
	testing.expect(t, ks.gc_object_count() >= 200_000, "the chain is alive")
	ks.call_method(it, inst, "drop")
	ks.gc_collect(it)
	testing.expectf(t, ks.gc_object_count() < 100, "%d objects left", ks.gc_object_count())
}

@(test) a_function_keeps_its_node_alive :: proc(t: ^testing.T) { // connected to somebody else's signal
	it, _ := gc_setup("var held = null\nfunc _ready():\n    pass\n")
	finalized = 0
	script, _ := ks.compile(it, "func on_hit():\n    print(1)\n", "other.ks")
	node := new(ks.Native)
	node.class_name = "Node"
	other := ks.instantiate(it, script, node)
	ks.gc_track_native(node, proc(n: ^ks.Native) { finalized += 1; free(n) }, 64)
	c := ks.new_callable()
	c.name, c.fn, c.bound = "on_hit", script.funcs["on_hit"], other
	ks.field_of(gc_test_inst, "held")^ = c
	node.instance = nil // what the engine does with a node that leaves
	ks.gc_collect(it)
	testing.expect_value(t, finalized, 0)
	ks.field_of(gc_test_inst, "held")^ = nil
	ks.gc_collect(it)
	testing.expect_value(t, finalized, 1)
}

@(test) every_token_has_a_text :: proc(t: ^testing.T) {
	for k in ks.Token_Kind { testing.expect(t, ks.token_text(k) != "" && ks.token_text(k) != "''", fmt.tprint(k)) }
}

// What people bring from other languages: the error says what is written here, and what it says works.
@(test)
what_is_written_elsewhere :: proc(t: ^testing.T) {
	for c in ([][3]string{ // what they write, something the error says, and that in a script
		{`", ".join(["a", "b"])`, `list.join(", ")`, `print(["a", "b"].join(", "))`},
		{`"a {}".format(3)`, `"Points: " + str(points)`, `print("Points: " + str(3))`},
		{`print(f"a {3}")`, `"Points: " + str(points)`, `print(3)`},
		{`"abc".startswith("a")`, `begins_with("a")`, `print("abc".begins_with("a"))`},
		{`"abc".indexOf("b")`, `find("a")`, `print("abc".find("b"))`},
		{`[1].push(2)`, `list.append(x)`, `[1].append(2)`},
		{`[1].push(2)`, `list.insert(0, x)`, `[1].insert(0, 2)`},
		{`[1].extend([2])`, `list + other`, `print([1] + [2])`},
		{`[1].remove(1)`, `list.erase(x)`, `[1].erase(1)`},
		{`[1].remove(0)`, `list.remove_at(i)`, `[1].remove_at(0)`},
		{`[1].contains(1)`, `x in list`, `print(1 in [1])`},
		{`[1].copy()`, `list.duplicate()`, `print([1].duplicate())`},
		{`[1].last()`, `list[-1]`, `print([1][-1])`},
		{`[1].shift()`, `list.pop_front()`, `print([1].pop_front())`},
		{`{"a": 1}.items()`, `for key in dict:`, `for key in {"a": 1}: print(key)`},
		{`{"a": 1}.has_key("a")`, `"key" in dict`, `print("a" in {"a": 1})`},
		{`{"a": 1}.pop("a")`, `dict.erase("key")`, `{"a": 1}.erase("a")`},
		{`{"a": 1}.length()`, `len(dict)`, `print(len({"a": 1}))`},
		{`print(Vec2(3, 4).magnitude())`, `length()`, `print(Vec2(3, 4).length())`},
		{`print(Vec2.ZERO)`, `Vec2(0, 0)`, `print(Vec2(0, 0))`},
		{`print(math.sin(1))`, `sin(x)`, `print(sin(1))`},
		{`print(random.randint(1, 6))`, `randi_range(1, 6)`, `print(randi_range(1, 6))`},
		{`randomize()`, `seed(7)`, `seed(7)`},
		{`print(isinstance(3, "int"))`, `typeof(x)`, `print(typeof(3))`},
		{`print(sorted([2, 1]))`, `list.sort()`, `[2, 1].sort()`},
		{`print(enumerate([2, 1]))`, `for i in len(list):`, `for i in len([2, 1]): print(i)`},
		{`print(delta)`, `_process(delta)`, `print(3)`},
	}) {
		expect_err(t, in_ready(c[0]), c[1])
		_, err := run_script(in_ready(c[2]))
		testing.expectf(t, err == "", "%s: %s", c[2], err)
	}
}
