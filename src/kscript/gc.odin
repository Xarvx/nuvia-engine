package kscript

// Garbage collector for KScript values: precise mark & sweep over every heap object a script can create
// (Array, Dict, Callable, Signal, Instance) plus the strings produced at runtime.
//
// Rules (see docs/GC.md):
//  * Heap objects are created through new_array / new_dict / new_callable / new_signal / gc_new_instance,
//    runtime strings are registered with gc_string (the string must be a fresh heap allocation).
//  * Collection only happens at a safe point: no script frame active (`gc_collect` checks it). The engine
//    calls it at the end of every frame when `gc_should_collect()`.
//  * Roots: interpreter globals + whatever the host marks in `Interp.gc_roots` (the engine marks the node
//    tree and active tweens). Native objects (nodes, ...) are not collected by this GC; they are traversed
//    through `Native_VTable.trace` and their attached `instance`.
//  * Host code that keeps a script Value beyond the current call (in a struct, map, ...) must either clone
//    strings it keeps or expose the value to the GC through `gc_roots` / `trace`.

GC_String :: struct { s: string, epoch: u32 }

// A host object whose lifetime the GC decides: when no root reaches `n` after marking, `finalize(n)` runs
// and must release the memory that owns it (it may NOT touch other tracked objects).
GC_Native :: struct { n: ^Native, finalize: proc(n: ^Native), size: int }

// size = its bytes, all in all.
gc_track_native :: proc(n: ^Native, finalize: proc(n: ^Native), size: int) {
	append(&gc.tracked, GC_Native{n, finalize, size})
	gc.since += units(size)
}

// What things weigh is counted in units of some 32 bytes: how much has been made, and how much is alive.
units :: proc(bytes: int) -> int { return 1 + bytes / 32 }
MEGABYTE :: 1 << 15 // units

GC_State :: struct {
	epoch:       u32,
	arrays:      [dynamic]^Array,
	dicts:       [dynamic]^Dict,
	callables:   [dynamic]^Callable,
	signals:     [dynamic]^Signal,
	instances:   [dynamic]^Instance,
	strings:     map[rawptr]GC_String, // data pointer -> owned string
	tracked:     [dynamic]GC_Native,   // host objects (nodes, tweens) reclaimed through a finalizer
	found:       [dynamic]Value,       // while marking: reached, but not looked inside yet
	since:       int,                  // units made since the last collection
	live:        int,                  // units alive after it
	requested:   bool,
	collections: int,
	freed_total: int,
}

gc: GC_State

GC_MIN_THRESHOLD :: 2 * MEGABYTE

// Starts from nothing, without freeing: for tests, where every one has a memory of its own.
gc_forget :: proc() { gc = GC_State{epoch = gc.epoch} }

new_callable :: proc() -> ^Callable {
	c := new(Callable)
	c.most = -1
	append(&gc.callables, c)
	gc.since += 1
	return c
}

new_signal :: proc(name: string) -> ^Signal {
	s := new(Signal)
	s.name = name
	append(&gc.signals, s)
	gc.since += 1
	return s
}

gc_new_instance :: proc() -> ^Instance {
	i := new(Instance)
	append(&gc.instances, i)
	gc.since += 4
	return i
}

// Registers a freshly allocated string (context.allocator) and returns it as a Value-ready string.
gc_string :: proc(s: string) -> string {
	if len(s) == 0 { return s }
	gc.strings[raw_data(s)] = GC_String{s, gc.epoch}
	gc.since += units(len(s))
	return s
}

// Number of live tracked objects (for stats/tests).
gc_object_count :: proc() -> int {
	return len(gc.arrays) + len(gc.dicts) + len(gc.callables) + len(gc.signals) + len(gc.instances) + len(gc.strings) + len(gc.tracked)
}

// When there is as much garbage as there may be living things: looking at all of them costs the same however much is thrown away.
gc_should_collect :: proc() -> bool { return gc.requested || gc.since > clamp(gc.live, GC_MIN_THRESHOLD, MAX_GARBAGE / 4) }

// Asks for a collection at the next safe point (scripts cannot collect in the middle of a call).
gc_request :: proc() { gc.requested = true }

// ---------------- marking ----------------

// Marks a value as reachable. What it holds is looked at later, from a list: a chain of a million objects does not need a
// million nested calls.
gc_mark_value :: proc(v: Value) {
	mark :: proc(epoch: ^u32) -> bool {
		if epoch^ == gc.epoch { return false }
		epoch^ = gc.epoch
		return true
	}
	switch x in v {
	case nil, bool, i64, f64, Vec2, Vec3:
	case string:    if len(x) > 0 { if e, ok := &gc.strings[raw_data(x)]; ok { e.epoch = gc.epoch } }
	case ^Array:    if x != nil && mark(&x.gc_epoch) && len(x.items) > 0 { append(&gc.found, v) }
	case ^Dict:     if x != nil && mark(&x.gc_epoch) && len(x.items) > 0 { append(&gc.found, v) }
	case ^Callable: if x != nil && mark(&x.gc_epoch) && (x.bound != nil || x.object != nil) { append(&gc.found, v) }
	case ^Signal:   if x != nil && mark(&x.gc_epoch) && len(x.listeners) > 0 { append(&gc.found, v) }
	case ^Instance: if x != nil && mark(&x.gc_epoch) { append(&gc.found, v) }
	case ^Native:   if x != nil && mark(&x.gc_epoch) { append(&gc.found, v) }
	}
}

@(private = "file")
look_inside :: proc() {
	for len(gc.found) > 0 {
		#partial switch x in pop(&gc.found) {
		case ^Array:    for item in x.items { gc_mark_value(item) }
		case ^Dict:     for _, item in x.items { gc_mark_value(item) }
		case ^Callable: gc_mark_value(x.bound); gc_mark_value(x.object)
		case ^Signal:   for l in x.listeners { gc_mark_value(l) }
		case ^Instance:
			for f in x.fields { gc_mark_value(f) }
			if x.owner != nil { gc_mark_value(x.owner) } // whoever can still run its code needs its node
		case ^Native:
			if x.instance != nil { gc_mark_value(x.instance) }
			if x.vt != nil && x.vt.trace != nil { x.vt.trace(x) }
		}
	}
}

// ---------------- collection ----------------

// Collects garbage. Returns the number of objects freed (0 when called at an unsafe point).
gc_collect :: proc(it: ^Interp) -> int {
	if it.depth != 0 || len(it.frames) != 0 { return 0 }
	gc.requested = false
	gc.epoch += 1
	for _, g in it.globals { gc_mark_value(g.value) }
	if it.gc_roots != nil { it.gc_roots() }
	look_inside()

	freed := 0
	live := 0

	// arrays
	n := 0
	for a in gc.arrays {
		if a.gc_epoch == gc.epoch { gc.arrays[n] = a; n += 1; live += units(len(a.items) * size_of(Value)) } else { delete(a.items); free(a); freed += 1 }
	}
	resize(&gc.arrays, n)

	// dicts (keys are owned by the dict)
	n = 0
	for d in gc.dicts {
		if d.gc_epoch == gc.epoch { gc.dicts[n] = d; n += 1; live += 1 + len(d.items) * DICT_ENTRY } else {
			for k in d.order { delete(k) }
			delete(d.order)
			delete(d.items)
			free(d)
			freed += 1
		}
	}
	resize(&gc.dicts, n)

	n = 0
	for c in gc.callables {
		if c.gc_epoch == gc.epoch { gc.callables[n] = c; n += 1; live += 1 } else { free(c); freed += 1 }
	}
	resize(&gc.callables, n)

	n = 0
	for s in gc.signals {
		if s.gc_epoch == gc.epoch { gc.signals[n] = s; n += 1; live += 1 } else { delete(s.listeners); free(s); freed += 1 }
	}
	resize(&gc.signals, n)

	n = 0
	for i in gc.instances {
		if i.gc_epoch == gc.epoch { gc.instances[n] = i; n += 1; live += 2 + units(len(i.fields) * size_of(Value)) } else { delete(i.fields); free(i); freed += 1 }
	}
	resize(&gc.instances, n)

	// host objects: unreachable ones are finalized (nodes, tweens)
	n = 0
	for t in gc.tracked {
		if t.n.gc_epoch == gc.epoch { gc.tracked[n] = t; n += 1; live += units(t.size) } else { t.finalize(t.n); freed += 1 }
	}
	resize(&gc.tracked, n)

	// strings
	dead := make([dynamic]rawptr, context.temp_allocator)
	for p, e in gc.strings {
		if e.epoch == gc.epoch { live += units(len(e.s)) } else { append(&dead, p) }
	}
	for p in dead {
		delete(gc.strings[p].s)
		delete_key(&gc.strings, p)
		freed += 1
	}

	gc.since = 0
	gc.live = live
	gc.collections += 1
	gc.freed_total += freed
	return freed
}
