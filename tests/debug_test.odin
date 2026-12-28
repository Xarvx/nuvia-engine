package tests

import "core:strings"
import "core:testing"
import ks "../src/kscript"

dbg_seen: [dynamic]string
dbg_script: [dynamic]Dbg_Step

Dbg_Step :: ks.Debug_Mode

// Records where the debugger stops and answers with the next mode from the script of the test.
dbg_pause :: proc(it: ^ks.Interp, path: string, line: int) {
	snap := ks.debug_snapshot(it)
	append(&dbg_seen, strings.concatenate({path, ":", itoa(line), strings.contains(snap, "L\ta\t") ? "+a" : ""}))
	next := ks.Debug_Mode.Run
	if len(dbg_seen) <= len(dbg_script) { next = dbg_script[len(dbg_seen) - 1] }
	ks.debug_resume(it, next)
}

itoa :: proc(n: int) -> string {
	buf: [16]u8
	i := len(buf)
	v := n
	if v == 0 { return "0" }
	for v > 0 { i -= 1; buf[i] = u8('0' + v % 10); v /= 10 }
	return strings.clone(string(buf[i:]), context.temp_allocator)
}

testing_note: string

DBG_SRC :: "func add(a, b):\n    var s = a + b\n    return s\n\nfunc _ready():\n    var x = 2\n    var y = add(x, 3)\n    print(y)\n"

run_debug :: proc(breaks: []int, steps: []Dbg_Step) -> []string {
	ks.gc_forget() // the collector keeps global lists allocated by earlier tests (whose memory the runner reuses)
	dbg_seen = make([dynamic]string) // fresh each run: a global dynamic array would keep the allocator of an earlier test
	dbg_script = make([dynamic]Dbg_Step)
	append(&dbg_script, ..steps)
	it: ks.Interp
	ks.interp_init(&it)
	it.on_print = capture_print
	captured = strings.builder_make()
	script, _ := ks.compile(&it, DBG_SRC, "d.ks")
	inst := ks.instantiate(&it, script, nil)
	m := make(map[int]bool)
	for b in breaks { m[b] = true }
	all := make(map[string]map[int]bool)
	all[strings.clone("d.ks")] = m
	it.dbg.pause = dbg_pause
	ks.debug_set_breaks(&it, all)
	ks.call_method(&it, inst, "_ready")
	if it.failed { testing_note = it.error }
	return dbg_seen[:]
}

@(test) debugger_stops_at_breakpoint_and_continues :: proc(t: ^testing.T) {
	seen := run_debug({7}, {.Run})
	testing.expect_value(t, len(seen), 1)
	if len(seen) == 1 { testing.expect_value(t, seen[0], "d.ks:7") }
	testing.expect_value(t, testing_note, "")
	testing.expect_value(t, strings.to_string(captured), "5\n")
}

@(test) debugger_steps_into_over_and_out :: proc(t: ^testing.T) {
	seen := run_debug({7}, {.Step_In, .Step_Over, .Step_Out, .Run})
	// 7 (break) -> into add: 2 (locals a, b) -> over: 3 -> out: back in _ready after the call: 8
	want := []string{"d.ks:7", "d.ks:2+a", "d.ks:3+a", "d.ks:8"}
	testing.expect_value(t, len(seen), len(want))
	for w, i in want { if i < len(seen) { testing.expect_value(t, seen[i], w) } }
}

@(test) debugger_step_over_skips_the_call :: proc(t: ^testing.T) {
	seen := run_debug({7}, {.Step_Over, .Run})
	testing.expect_value(t, len(seen), 2)
	if len(seen) == 2 { testing.expect_value(t, seen[1], "d.ks:8") }
}

@(test) debugger_without_pause_hook_is_inert :: proc(t: ^testing.T) {
	out, err := run_script(DBG_SRC)
	testing.expect_value(t, err, "")
	testing.expect_value(t, out, "5\n")
}
