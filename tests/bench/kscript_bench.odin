package bench

// How fast KScript runs: `.\build.ps1 -Bench`. Each case is a script with a `run()` that repeats something N times; what is
// printed is the time of ONE repetition (best of several runs), so numbers can be compared before and after a change.

import "core:fmt"
import "core:os"
import "core:strings"
import "core:time"
import "../../src/engine"
import ks "../../src/kscript"

Case :: struct {
	name: string,
	n:    int, // repetitions inside run()
	src:  string,
}

CASES := []Case{
	{"while loop, i += 1", 1_000_000, "func run():\n    var i = 0\n    while i < 1000000:\n        i += 1\n"},
	{"for loop, sum", 1_000_000, "func run():\n    var s = 0\n    for i in 1000000:\n        s += i\n"},
	{"if / elif / else", 500_000, "func run():\n    var a = 0\n    for i in 500000:\n        if i % 3 == 0:\n            a += 1\n        elif i % 3 == 1:\n            a -= 1\n        else:\n            a += 2\n"},
	{"float maths", 500_000, "func run():\n    var x = 0.5\n    for i in 500000:\n        x = x * 1.0001 + 0.25 - x / 3.0\n"},
	{"fib(22), one call", 57_313, "func fib(n):\n    if n < 2:\n        return n\n    return fib(n - 1) + fib(n - 2)\nfunc run():\n    fib(22)\n"},
	{"typed call add(a, b)", 300_000, "func add(a: int, b: int) -> int:\n    return a + b\nfunc run():\n    var s: int = 0\n    for i in 300000:\n        s = add(s, i)\n"},
	{"field hp -= 1", 500_000, "var hp: int = 0\nfunc run():\n    for i in 500000:\n        hp -= 1\n"},
	{"built-in sin(x)", 300_000, "func run():\n    var x = 0.0\n    for i in 300000:\n        x = sin(x) + 1.0\n"},
	{"Vec2 maths", 300_000, "func run():\n    var p = Vec2(0, 0)\n    var v = Vec2(1, 2)\n    for i in 300000:\n        p = p + v * 0.5\n"},
	{"v.x += 1", 300_000, "func run():\n    var v = Vec2(1, 2)\n    for i in 300000:\n        v.x += 1\n"},
	{"array append", 200_000, "func run():\n    var a = []\n    for i in 200000:\n        a.append(i)\n"},
	{"array read a[i]", 500_000, "var a = range(1000)\nfunc run():\n    var s = 0\n    for k in 500:\n        for i in 1000:\n            s += a[i]\n"},
	{"dict read / write", 200_000, "var d = {\"x\": 0}\nfunc run():\n    for i in 200000:\n        d[\"x\"] = d[\"x\"] + 1\n"},
	{"text str(i) + \"a\"", 100_000, "func run():\n    var s = \"\"\n    for i in 100000:\n        s = str(i) + \"a\"\n"},
	{"node read position", 200_000, "func run():\n    var p = Vec2(0, 0)\n    for i in 200000:\n        p = position\n"},
	{"node position += v", 200_000, "func run():\n    var v = Vec2(1, 0)\n    for i in 200000:\n        position += v\n"},
	{"other node n.rotation = r", 200_000, "func run():\n    var n = self\n    for i in 200000:\n        n.rotation = 2.5\n"},
	{"node color (array)", 100_000, "func run():\n    var c = 0\n    for i in 100000:\n        c = color\n"},
	{"node method get_child_count()", 200_000, "func run():\n    for i in 200000:\n        get_child_count()\n"},
	{"signal emit, 1 listener", 200_000, "signal hit(d)\nvar t = 0\nfunc on_hit(d):\n    t += d\nfunc run():\n    hit.connect(self.on_hit)\n    for i in 200000:\n        hit.emit(1)\n"},
}

owner: ^engine.Node // the node that carries the script: the only thing the collector must keep

main :: proc() {
	only := len(os.args) > 1 ? os.args[1] : ""
	engine.g = new(engine.Engine)
	it := &engine.g.interp
	ks.interp_init(it)
	it.on_error = proc(msg: string) { fmt.println("  ERROR:", msg) }
	it.gc_roots = proc() { if owner != nil { ks.gc_mark_value(&owner.native) } }
	for c, i in CASES {
		if only != "" && !strings.contains(c.name, only) { continue }
		script, err := ks.compile(it, c.src, fmt.aprintf("case%d.ks", i))
		if err != "" { fmt.println(c.name, "->", err); continue }
		owner = engine.node_new(.ColorRect)
		inst := ks.instantiate(it, script, &owner.native)
		best := max(f64)
		for _ in 0 ..< 5 {
			from := time.tick_now()
			ks.call_method(it, inst, "run")
			best = min(best, f64(time.duration_nanoseconds(time.tick_since(from))))
			ks.gc_collect(it)
			free_all(context.temp_allocator)
		}
		fmt.printfln("%-32s %8.1f ns", c.name, best / f64(c.n))
	}
}
