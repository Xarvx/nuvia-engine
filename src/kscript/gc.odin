package kscript

// Garbage collector for KScript values: precise mark & sweep over every heap object a script can create
// (Array, Dict, Callable, Signal, Instance) plus the strings produced at runtime.
//
// Rules (see docs/GC.md):
//  * Heap objects are created through new_array / new_dict / new_callable / new_signal / gc_new_instance,
//    runtime strings are registered with gc_string (the string must be a fresh heap allocation).
//  * Collection only happens at a safe point: no script frame active (it is checked). The engine calls `gc_step` at the end of
//    every frame: what is garbage is found out at once, and freed little by little in the next frames.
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
	n.gc_epoch = gc.epoch
	append(&gc.tracked, GC_Native{n, finalize, size})
	gc.since += units(size)
}

// Something that is tracked takes so many bytes more than when it was born.
gc_grew :: proc(bytes: int) { gc.since += units(bytes) }

// What things weigh is counted in units of some 32 bytes: how much has been made, and how much is alive. It is what they take from the
// system, not only what is in them: a dictionary with a single thing inside is nearly a kilobyte.
units :: proc(bytes: int) -> int { return 1 + bytes / 32 }
@(private) ARRAY_UNITS :: 2  // an empty list
@(private) FIRST_ITEMS :: 6  // the room it asks for when the first thing is put in it
@(private) DICT_UNITS  :: 3
@(private) FIRST_ENTRY :: 20 // the same, for a dictionary
@(private) ENTRY_UNITS :: 5  // each thing in it, with its key
@(private) TEXT_BYTES  :: 80 // of each text, besides its letters: its place in `strings`
@(private) SMALL_UNITS :: 3  // a signal, a function that is kept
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
	sweep:       Sweep,
	since:       int,                  // units made since the last collection
	live:        int,                  // units alive after it
	requested:   bool,
	collections: int,
	freed_total: int,
}

gc: GC_State

GC_MIN_THRESHOLD :: 6 * MEGABYTE

// Starts from nothing, without freeing: for tests, where every one has a memory of its own.
gc_forget :: proc() { gc = GC_State{epoch = gc.epoch} }

new_callable :: proc() -> ^Callable {
	c := new(Callable)
	c.most, c.gc_epoch = -1, gc.epoch
	append(&gc.callables, c)
	gc.since += SMALL_UNITS
	return c
}

new_signal :: proc(name: string) -> ^Signal {
	s := new(Signal)
	s.name, s.gc_epoch = name, gc.epoch
	append(&gc.signals, s)
	gc.since += SMALL_UNITS
	return s
}

gc_new_instance :: proc() -> ^Instance {
	i := new(Instance)
	i.gc_epoch = gc.epoch
	append(&gc.instances, i)
	gc.since += 4
	return i
}

// Registers a freshly allocated string (context.allocator) and returns it as a Value-ready string.
gc_string :: proc(s: string) -> string {
	if len(s) == 0 { return s }
	gc.strings[raw_data(s)] = GC_String{s, gc.epoch}
	gc.since += units(len(s) + TEXT_BYTES)
	return s
}

// How many objects there are, also the ones that nobody can reach and are still to be freed.
gc_object_count :: proc() -> int {
	gone := gc.sweep.on && gc.sweep.kind != .Strings ? gc.sweep.read - gc.sweep.kept : 0
	return len(gc.arrays) + len(gc.dicts) + len(gc.callables) + len(gc.signals) + len(gc.instances) + len(gc.strings) + len(gc.tracked) - gone
}

// The same, only of the host's.
gc_tracked_count :: proc() -> int { return len(gc.tracked) - (gc.sweep.on && gc.sweep.kind == .Tracked ? gc.sweep.read - gc.sweep.kept : 0) }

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

// At the end of every frame. When it is time, a collection begins: it finds out what can still be reached. The rest is freed little
// by little in the frames that come, because thousands of things at once are seen as a jerk in the game. true = one is over.
gc_step :: proc(it: ^Interp) -> (over: bool) {
	if it.depth != 0 || len(it.frames) != 0 { return false }
	if gc.requested { gc_collect(it); return true }
	over = sweep_some(gc.sweep.pace)
	if gc_should_collect() {
		if sweep_some(max(int)) { over = true } // there is as much garbage again: first, what was left of the last time
		mark_all(it)
	}
	return
}

// All of it at once. Returns the number of objects freed (0 when called at an unsafe point).
gc_collect :: proc(it: ^Interp) -> int {
	if it.depth != 0 || len(it.frames) != 0 { return 0 }
	before := gc.freed_total
	sweep_some(max(int))
	mark_all(it)
	sweep_some(max(int))
	return gc.freed_total - before
}

// Finds out what is alive: from here on, whatever has another `epoch` is garbage, and nobody can reach it any more. What is made
// while the garbage is being freed is born with this one.
@(private = "file")
mark_all :: proc(it: ^Interp) {
	gc.requested = false
	gc.epoch += 1
	for _, g in it.globals { gc_mark_value(g.value) }
	if it.gc_roots != nil { it.gc_roots() }
	look_inside()
	gc.since = 0
	gc.sweep = {on = true, dead = gc.sweep.dead, pace = max(SWEEP_LEAST, gc_object_count() / SWEEP_FRAMES)}
}

SWEEP_FRAMES :: 20   // it is over in about these many
SWEEP_LEAST  :: 1000 // objects in each one

// Where the freeing is: one kind of thing after another.
Sweep :: struct {
	on:         bool,
	kind:       enum { Arrays, Dicts, Callables, Signals, Instances, Tracked, Strings },
	read, kept: int,             // in the list of that kind: how many have been looked at, and how many of them stay
	dead:       [dynamic]string, // the texts that go
	live:       int,             // units of what stays
	pace:       int,             // objects per frame
}

// Goes on with it for so many objects. true = it has just finished.
@(private = "file")
sweep_some :: proc(most: int) -> bool {
	s := &gc.sweep
	if !s.on { return false }
	left := most
	for {
		done: bool
		switch s.kind {
		case .Arrays:    done = sweep_list(&gc.arrays, &left, proc(a: ^Array) -> int { return ARRAY_UNITS + cap(a.items) * size_of(Value) / 32 }, proc(a: ^Array) { delete(a.items); free(a) })
		case .Dicts:     done = sweep_list(&gc.dicts, &left, proc(d: ^Dict) -> int { return DICT_UNITS + (len(d.items) > 0 ? FIRST_ENTRY : 0) + len(d.items) * ENTRY_UNITS }, proc(d: ^Dict) {
			for k in d.order { delete(k) } // the keys are its own
			delete(d.order)
			delete(d.items)
			free(d)
		})
		case .Callables: done = sweep_list(&gc.callables, &left, proc(c: ^Callable) -> int { return SMALL_UNITS }, proc(c: ^Callable) { free(c) })
		case .Signals:   done = sweep_list(&gc.signals, &left, proc(s: ^Signal) -> int { return SMALL_UNITS + len(s.listeners) }, proc(s: ^Signal) { delete(s.listeners); free(s) })
		case .Instances: done = sweep_list(&gc.instances, &left, proc(i: ^Instance) -> int { return 2 + units(len(i.fields) * size_of(Value)) }, proc(i: ^Instance) { delete(i.fields); free(i) })
		case .Tracked:   done = sweep_list(&gc.tracked, &left, proc(t: GC_Native) -> int { return units(t.size) }, proc(t: GC_Native) { t.finalize(t.n) })
		case .Strings:
			if !sweep_strings(&left) { return false }
			s.on = false
			gc.live = s.live
			gc.collections += 1
			return true
		}
		if !done { return false }
		s.kind = auto_cast (int(s.kind) + 1)
	}
}

// The ones that stay move to the front, over the ones that are gone. Meanwhile there may be new ones at the end: they stay.
@(private = "file")
sweep_list :: proc(list: ^[dynamic]$T, left: ^int, weigh: proc(x: T) -> int, undo: proc(x: T)) -> (done: bool) {
	s := &gc.sweep
	for ; s.read < len(list); s.read += 1 {
		if left^ <= 0 { return false }
		left^ -= 1
		x := list[s.read]
		when T == GC_Native { alive := x.n.gc_epoch == gc.epoch } else { alive := x.gc_epoch == gc.epoch }
		if alive { list[s.kept] = x; s.kept += 1; s.live += weigh(x) } else { undo(x); gc.freed_total += 1 }
	}
	resize(list, s.kept)
	s.read, s.kept = 0, 0
	return true
}

// A map cannot be left half seen when things are put in it: which ones go is worked out in one pass.
@(private = "file")
sweep_strings :: proc(left: ^int) -> (done: bool) {
	s := &gc.sweep
	if s.read == 0 {
		s.read = 1
		for _, e in gc.strings { if e.epoch == gc.epoch { s.live += units(len(e.s) + TEXT_BYTES) } else { append(&s.dead, e.s) } }
	}
	for len(s.dead) > 0 {
		if left^ <= 0 { return false }
		left^ -= 1
		text := pop(&s.dead)
		delete_key(&gc.strings, raw_data(text)) // first: once it is freed, another one may be born in the same place
		delete(text)
		gc.freed_total += 1
	}
	return true
}
