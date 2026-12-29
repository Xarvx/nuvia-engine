package tests

import "base:runtime"
import "core:fmt"
import "core:math"
import "core:math/rand"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:testing"
import "core:time"
import "../src/engine"
import ks "../src/kscript"

// Everything that a script can call, with everything that it can be given by mistake: a text where a number goes, what is not there, a node
// that was freed, an infinite number, a list inside itself. It may say that it is wrong as many times as it is, but nothing here can close
// a game, stop it for long, or leave in a node a number that is not one.
//
// To look for more: NUVIA_NONSENSE="1000 20000" (scenes: from which one, and how many; the calls are all that there are, and not only some).
// If one of the scenes never comes back, build/nonsense.txt says which one, and that one alone ("1000 1") writes there all that it does.

NONSENSE :: 40 // values

// The value number `i`. Lists and dictionaries are new ones each time: whoever gets one may change it.
nonsense :: proc(i: int) -> ks.Value {
	INF :: math.INF_F64
	list :: proc(items: ..ks.Value) -> ks.Value { a := ks.new_array(len(items)); append(&a.items, ..items); return a }
	switch i {
	case 0:  return nil
	case 1:  return true
	case 2:  return i64(0)
	case 3:  return i64(-1)
	case 4:  return i64(3)
	case 5:  return max(i64)
	case 6:  return min(i64)
	case 7:  return 0.5
	case 8:  return -1e300
	case 9:  return f64(INF)
	case 10: return math.nan_f64()
	case 11: return ""
	case 12: return "x"
	case 13: return "ñandú €, a,b"
	case 14: return "%05d"
	case 15: return "%-7.3f|%x"
	case 16: return "%"
	case 17: return " -12.5e3 "
	case 18: return "\xff\xfe\x80" // no letters at all
	case 19: return ks.Vec2{}
	case 20: return ks.Vec2{1, -2}
	case 21: return ks.Vec2{math.INF_F32, 3e38}
	case 22: return ks.Vec3{}
	case 23: return ks.Vec3{1e30, -2, math.nan_f32()}
	case 24: return list()
	case 25: return list(i64(1), "x", nil, -1.5)
	case 26: return list("b", "a", "")
	case 27: return list(ks.Vec2{1, 2}, ks.Vec2{-3, 4})
	case 28: a := list(i64(1)).(^ks.Array); append(&a.items, a); return a // it is inside itself
	case 29: return ks.new_dict()
	case 30: d := ks.new_dict(); ks.dict_set(d, "a", i64(1)); ks.dict_set(d, "itself", d); return d
	case 31: return &engine.node_new(.Sprite2D, "New").native
	case 32: return &engine.g.root.native
	case 33: n := engine.node_new(.Node2D, "Gone"); n.freed, n.native.dead = true, true; return &n.native
	case 34: return engine.g.interp.globals["print"].value
	case 35: return engine.g.interp.globals["Sprite2D"].value
	case 36: return engine.g.interp.globals["Game"].value
	case 37: return ks.new_signal("nobody")
	case 38: return list(0.5, f64(INF), math.nan_f64())
	case 39: return "a long text of many words that goes on and on"
	}
	return nil
}

@(private = "file") FEW := [?]int{0, 3, 5, 8, 10, 12, 15, 21, 25, 30, 33, 34} // when there are many places to fill

@(private = "file")
Try :: struct {
	inst:    ^ks.Instance,
	calls:   int,
	slow:    f64, // seconds of the one that took longest
	slowest: string,
}

@(private = "file")
rounds_asked :: proc() -> (first, count: int, asked: bool) {
	words := strings.fields(os.get_env("NUVIA_NONSENSE", context.temp_allocator), context.temp_allocator)
	if len(words) != 2 { return 1, 1000, false }
	first, _ = strconv.parse_int(words[0])
	count, _ = strconv.parse_int(words[1])
	return first, count, true
}

// What never ends is stopped in less than a second, and after ten if the computer is very slow.
@(private = "file")
nothing_was_long :: proc(t: ^testing.T, what: string, seconds: f64) {
	_, _, asked := rounds_asked()
	testing.expectf(t, seconds < (asked ? 1 : 12), "%s took %.2f s", what, seconds)
	if asked { fmt.printfln("the slowest: %s, %.2f s", what, seconds) }
}

@(private = "file")
nonsense_script :: proc(t: ^testing.T, name, source: string) -> (y: Try, ok: bool) {
	project_with({"nonsense.nscn", fmt.tprintf("[Node2D] Nonsense\n    script = \"%s\"\n", name)}, {name, source})
	engine.g.scenes = nil
	ok = engine.change_scene("nonsense.nscn")
	if ok { y.inst = engine.g.root.children[0].native.instance }
	ok &&= y.inst != nil
	testing.expectf(t, ok, "%s: %s", name, what_it_said())
	return
}

// Calls a function of the script with some of those values, and looks at how long it takes.
@(private = "file")
try_it :: proc(y: ^Try, name: string, which: ..int) {
	a: [6]ks.Value
	for k, i in which { a[i] = nonsense(k) }
	begun := time.tick_now()
	ks.call_method(&engine.g.interp, y.inst, name, ..a[:len(which)])
	took := time.duration_seconds(time.tick_since(begun))
	if took > y.slow { y.slow = took; delete(y.slowest); y.slowest = fmt.aprintf("%s%v", name, which) }
	y.calls += 1
	if y.calls % 512 == 0 {
		ks.gc_collect(&engine.g.interp)
		strings.builder_reset(&told)
		free_all(context.temp_allocator)
	}
}

// The ways of filling so many places: some of them, always the same ones, or all if it was asked. The first place, with `first`, when it is given.
@(private = "file")
try_all :: proc(y: ^Try, name: string, places: int, first: []int = nil) {
	SOME :: 400
	all: [NONSENSE]int
	for &k, i in all { k = i }
	_, _, asked := rounds_asked()
	of := [6][]int{0 = len(first) > 0 ? first : all[:]}
	for i in 1 ..< places { of[i] = places <= 2 || !asked ? all[:] : FEW[:] }
	if places == 0 { try_it(y, name); return }
	if places > 3 && asked { of[0] = FEW[:] }
	which, at: [6]int
	if places > 1 && !asked {
		for _ in 0 ..< SOME {
			for i in 0 ..< places { which[i] = rand.choice(of[i]) }
			try_it(y, name, ..which[:places])
		}
		return
	}
	for {
		for i in 0 ..< places { which[i] = of[i][at[i]] }
		try_it(y, name, ..which[:places])
		i := 0
		for ; i < places; i += 1 { at[i] += 1; if at[i] < len(of[i]) { break }; at[i] = 0 }
		if i == places { return }
	}
}

@(private = "file") NAMES := [6]string{"a", "b", "c", "d", "e", "f"}

@(private = "file")
write_func :: proc(sb: ^strings.Builder, name, before, call: string, places: int, skip := 0) {
	fmt.sbprintf(sb, "func %s(%s):\n    %s%s(%s)\n", name, strings.join(NAMES[:places], ", ", context.temp_allocator), before, call, strings.join(NAMES[skip:places], ", ", context.temp_allocator))
}

@(test)
the_language_with_nonsense :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		it := &engine.g.interp
		sb := strings.builder_make()
		strings.write_string(&sb, "extends Node2D\n")
		Todo :: struct { name: string, places: int, first: []int }
		todo := make([dynamic]Todo)

		// the functions that every script has
		for name, global in it.globals {
			c, is_fn := global.value.(^ks.Callable)
			if !is_fn || c.builtin == nil { continue }
			for n in c.least ..= min(c.most < 0 ? c.least + 2 : c.most, 5) {
				f := fmt.aprintf("f%d_%s", n, name)
				write_func(&sb, f, "return ", name, n)
				append(&todo, Todo{f, n, nil})
			}
		}
		// the methods of texts, lists, dictionaries and vectors
		OF := #partial [ks.Type][]int{.String = {11, 12, 13, 14, 17, 18, 39}, .Array = {24, 25, 26, 27, 28, 38}, .Dict = {29, 30}, .Vec2 = {19, 20, 21}, .Vec3 = {22, 23}}
		for type in ks.Type {
			names := make([dynamic]string)
			if len(OF[type]) > 0 { ks.method_names(type, &names) }
			for m in names {
				for n in 0 ..= 3 {
					f := fmt.aprintf("m%d_%v_%s", n, type, m)
					write_func(&sb, f, "return ", fmt.tprintf("a.%s", m), n + 1, 1)
					append(&todo, Todo{f, n + 1, OF[type]})
				}
			}
		}
		// what is written with signs
		for op in ([]string{"+", "-", "*", "/", "%", "**", "==", "!=", "<", "<=", ">", ">=", "and", "or", "in", "not in"}) {
			f := fmt.aprintf("op%d", len(todo))
			fmt.sbprintf(&sb, "func %s(a, b):\n    return a %s b\n", f, op)
			append(&todo, Todo{f, 2, nil})
		}
		for op in ([]string{"+=", "-=", "*=", "/=", "%="}) {
			f := fmt.aprintf("into%d", len(todo))
			fmt.sbprintf(&sb, "func %s(a, b):\n    a %s b\n    return a\n", f, op)
			append(&todo, Todo{f, 2, nil})
			f = fmt.aprintf("inside%d", len(todo))
			fmt.sbprintf(&sb, "func %s(a, b, c):\n    a[b] %s c\n    return a\n", f, op)
			append(&todo, Todo{f, 3, nil})
		}
		for code in ([]string{
			"return -a", "return not a", "return a.x", "return a.nothing", "return a()", "return a[0]", "return a[-1]", "return $Nobody.position",
			"for x in a:\n        return x", "for i in a:\n        pass", "match a:\n        1: return 1\n        \"x\": return 2\n        _: return 3",
			"if a:\n        return 1\n    elif not a:\n        return 2", "var x: int = a\n    return x", "var x: float = a\n    return x", "var x: String = a\n    return x",
			"var x: Vec2 = a\n    return x", "var x: Array = a\n    return x", "var x: Sprite2D = a\n    return x", "return str(a) + typeof(a)", "print(a)", "position = a",
			"a.emit(a)", "a.connect(a)", "a.disconnect(a)", "return a.size() if a else a", "return {\"k\": a}", "return [a, [a]]",
		}) {
			f := fmt.aprintf("one%d", len(todo))
			fmt.sbprintf(&sb, "func %s(a):\n    %s\n", f, code)
			append(&todo, Todo{f, 1, nil})
		}
		for code in ([]string{
			"return a[b]", "a.x = b\n    return a", "a.position = b\n    return a", "return a(b)", "return a if b else a", "return a < b < a", "return {str(a): b}",
			"match a:\n        b: return 1\n        _: return 2", "for x in a:\n        x = b\n    return a", "a.connect(b)\n    a.emit(b)", "return a.sort_by(b)", "return (a % b) + str(b)",
		}) {
			f := fmt.aprintf("two%d", len(todo))
			fmt.sbprintf(&sb, "func %s(a, b):\n    %s\n", f, code)
			append(&todo, Todo{f, 2, nil})
		}
		fmt.sbprintf(&sb, "func put(a, b, c):\n    a[b] = c\n    return a\nfunc formats(a, b, c):\n    return a %% [b, c]\n")
		append(&todo, Todo{"put", 3, nil}, Todo{"formats", 3, nil})

		y, ok := nonsense_script(t, "nonsense.ks", strings.to_string(sb))
		if !ok { return }
		rand.reset(1)
		for x in todo { try_all(&y, x.name, x.places, x.first) }
		nothing_was_long(t, y.slowest, y.slow)
	})
}

@(private = "file") one_alone: bool

@(private = "file")
some :: proc(of: []$T) -> T { return of[rand.int_max(len(of))] }

@(private = "file")
odd_number :: proc() -> f64 { return some([]f64{0, 0, 1e-30, 0.01, 0.5, 1, 1, 2, -1, 7, 45, 90, -90, 180, 1000, -1000, 1e6, -1e6, 1e12, -1e20, 1e30, 3e38, -3e38, 1e300}) }
@(private = "file")
odd_pair :: proc() -> ks.Vec2 { return {f32(clamp(odd_number(), -3e38, 3e38)), f32(clamp(odd_number(), -3e38, 3e38))} }
@(private = "file")
odd_color :: proc() -> ks.Value { return some([]ks.Value{"red", "#00ff0080", "#fff", engine.color_value({f32(odd_number()), 0.5, 1, 1}), engine.color_value({1, 1, 1, 0})}) }
@(private = "file")
odd_text :: proc() -> ks.Value {
	return some([]ks.Value{"", "x", " ", "N1", "ui_accept", "ñandú €", "one, two:3, four", "a\nb\n\nc\t", "\xff\xfe", "%s{}", "ab\u05d0\u05d1 12", "\u0000", strings.repeat("many words ", 300, context.temp_allocator), strings.repeat("W", 3000, context.temp_allocator)})
}
@(private = "file")
odd_list :: proc(one: proc() -> ks.Value, most: int) -> ks.Value {
	a := ks.new_array()
	for _ in 0 ..< rand.int_max(most + 1) { append(&a.items, one()) }
	return a
}

// What a property may be given, but nobody expects.
@(private = "file")
odd :: proc(p: ^engine.Prop) -> ks.Value {
	switch p.name {
	case "texture", "texture_down", "texture_stick": return some([]ks.Value{"", "sheet.png", "sheet.png", "tiles.png", "button.png", "nobody.png", "font.ttf"})
	case "model":            return some([]ks.Value{"", "mill.glb", "mill.glb", "rock.obj", "sheet.png"})
	case "font":             return some([]ks.Value{"", "font.ttf", "tiles.png"})
	case "animations":       return some([]ks.Value{"", "walk: 0-3 @ 8", "walk: 0-3, jump: 99-2, : , stand", "x: -5-1e9"})
	case "animation":        return some([]ks.Value{"", "walk", "nothing"})
	case "map":              return some([]ks.Value{"", "0,1,2/1,,1", ".", "0,1,99999999/-5", strings.repeat("1,2,3/", 400, context.temp_allocator)})
	case "solid_tiles":      return some([]ks.Value{"", "0-9", "1, 2, 900000", "*", "-3-x"})
	case "points":           return odd_list(proc() -> ks.Value { return odd_pair() }, 12)
	case "texture_repeat":   return some([]ks.Value{odd_pair(), odd_number(), ks.Vec3{1, 2, 3}})
	}
	switch p.type {
	case .Bool:   return rand.int_max(2) == 0
	case .Int:    return some([]ks.Value{i64(0), i64(1), i64(-1), i64(3), i64(12), i64(1000), max(i64), min(i64)})
	case .Float:  return odd_number()
	case .Text:   return odd_text()
	case .Vec2:   return odd_pair()
	case .Vec3:   a, b := odd_pair(), odd_pair(); return ks.Vec3{a.x, a.y, b.x}
	case .Color:  return odd_color()
	case .Choice: return some(p.names())
	case .Layers: return some([]ks.Value{i64(0), i64(1), i64(-1), max(i64), "nobody", odd_list(proc() -> ks.Value { return i64(rand.int_max(40)) - 2 }, 5)})
	case .Range:  return rand.int_max(2) == 0 ? ks.Value(odd_number()) : odd_pair()
	case .Colors: return rand.int_max(3) == 0 ? odd_color() : odd_list(odd_color, 12)
	case .Signal, .Own:
	}
	return nonsense(rand.int_max(NONSENSE))
}

// What a method may be given: what its declaration says, or anything at all.
@(private = "file")
odd_argument :: proc() -> ks.Value {
	switch rand.int_max(8) {
	case 0, 1: return odd_number()
	case 2:    return odd_pair()
	case 3:    a := odd_pair(); return ks.Vec3{a.x, a.y, 1}
	case 4:    return some([]ks.Value{"walk", "sheet.png", "turn", "N1", "../N2", "/root/N3", "x"})
	case 5:    return i64(rand.int_max(20)) - 3
	case 6:    all := engine.g.root.children; return &all[rand.int_max(len(all))].native
	}
	return nonsense(rand.int_max(NONSENSE))
}

// The property of a node that has a number that is none, if there is one. (What is worked out from where all that holds it is, may
// have no end: something at 3e38 inside something a hundred times as big.)
@(private = "file")
no_number :: proc(n: ^engine.Node) -> string {
	for &p in engine.PROPS {
		if n.kind not_in p.kinds || p.type == .Signal || p.name == "global_position" || p.name == "forward" || p.name == "right" || p.name == "up" { continue }
		v, _ := engine.node_get_value(n, p.name)
		#partial switch x in v {
		case f64:     if x - x != 0 { return p.name }
		case ks.Vec2: if x - x != {} { return p.name }
		case ks.Vec3: if x - x != {} { return p.name }
		}
	}
	return ""
}

// Small scenes that nobody would make: nodes of all kinds, some inside others, with their properties as far as each one goes, and with
// all that they can do done to them while the game goes on and is drawn.
@(test)
the_nodes_with_nonsense :: proc(t: ^testing.T) {
	with_screen(t, proc(t: ^testing.T) {
		project_with({"main.ks", "extends Node2D\n"})
		for f in ([][2]string{{"animation/sheet.png", "sheet.png"}, {"tilemap/tiles.png", "tiles.png"}, {"menus/button.png", "button.png"}, {"animation3d/windmill.glb", "mill.glb"}, {"models3d/rock.obj", "rock.obj"}, {"lamplighter/font.ttf", "font.ttf"}}) {
			data, _ := os.read_entire_file(fmt.tprintf("examples/%s", f[0]), context.temp_allocator)
			_ = os.write_entire_file(fmt.tprintf("build/test_project/%s", f[1]), data)
		}
		it, g, rest := &engine.g.interp, engine.g, 0.0
		slow, slow_round, large, large_round := 0.0, 0, uint(0), 0
		said, known := strings.builder_make(), make(map[string]bool)
		tell :: proc(sb: ^strings.Builder, format: string, args: ..any) {
			fmt.sbprintfln(sb, format, ..args)
			if one_alone { _ = os.write_entire_file("build/nonsense.txt", sb.buf[:]) }
		}
		first, count, _ := rounds_asked()
		one_alone = count == 1
		for round in first ..< first + count {
			rand.reset(u64(round))
			strings.builder_reset(&said)
			if count > 1000 { _ = os.write_entire_file("build/nonsense.txt", fmt.tprint(round)) }
			begun := time.tick_now()
			for i in 0 ..< 1 + rand.int_max(6) {
				n := engine.node_new(rand.choice_enum(engine.Node_Kind), fmt.tprintf("N%d", i))
				holder := g.root
				for rand.int_max(3) > 0 && len(holder.children) > 0 { holder = rand.choice(holder.children[:]) }
				engine.node_add_child(holder, n)
				tell(&said, "%v %s in %s", n.kind, n.name, holder.name)
				few := rand.int_max(5) + 1
				for &p in engine.PROPS {
					if n.kind not_in p.kinds || p.name == "script" || p.name == "name" || rand.int_max(5) >= few { continue }
					v := odd(&p)
					_, problem := engine.node_set(n, p.name, v)
					if problem == "" { tell(&said, "    %s = %s", p.name, ks.short_value(v)) }
				}
			}
			for turn in 0 ..< 3 {
				engine.step(1.0 / 60, &rest)
				engine.draw_frame()
				all := make([dynamic]^engine.Node, context.temp_allocator)
				append(&all, ..g.root.children[:])
				for i := 0; i < len(all); i += 1 { append(&all, ..all[i].children[:]) }
				for n in all {
					if n.freed { continue }
					if wrong := no_number(n); wrong != "" && fmt.tprint(n.kind, wrong) not_in known {
						known[fmt.aprint(n.kind, wrong)] = true
						testing.expectf(t, false, "round %d: the %s of %s is no number\n%s", round, wrong, n.name, strings.to_string(said))
					}
					if turn == 2 { continue }
					for &m in engine.node_methods() {
						if n.kind not_in m.kinds || n.freed || rand.int_max(3) == 0 { continue }
						a: [6]ks.Value
						k := m.host.least + rand.int_max((m.host.more ? m.host.least + 1 : len(m.host.params)) - m.host.least + 1)
						for i in 0 ..< k { a[i] = odd_argument() }
						tell(&said, "%s.%s(%v)", n.name, m.host.name, a[:k])
						n.native.vt.call(it, &n.native, m.host.name, a[:k])
						ks.report_if_failed(it)
					}
				}
			}
			if s := strings.to_string(told); strings.contains(s, "cannot be drawn") {
				testing.expectf(t, false, "round %d: %s\n%s", round, s, strings.to_string(said))
				return
			}
			if took := time.duration_seconds(time.tick_since(begun)); took > slow { slow, slow_round = took, round }
			if used := runtime.global_default_temp_allocator_data.arena.total_used; used > large { large, large_round = used, round }
			for len(g.root.children) > 0 { engine.node_destroy(g.root.children[len(g.root.children) - 1]) }
			strings.builder_reset(&told)
			if round % 16 == 0 { ks.gc_collect(it) }
			engine.frame_over()
		}
		nothing_was_long(t, fmt.tprintf("round %d", slow_round), slow)
		testing.expectf(t, large < 64 << 20, "round %d took %d MB for its frames", large_round, large >> 20)
		if _, _, asked := rounds_asked(); asked { fmt.printfln("the largest: round %d, %d MB", large_round, large >> 20) }
	})
}

@(test)
the_objects_with_nonsense :: proc(t: ^testing.T) {
	_ = os.set_env("NUVIA_SAVE_DIR", "build/test_nonsense")
	os.make_directory_all("build/test_nonsense")
	defer os.unset_env("NUVIA_SAVE_DIR")
	with_game(t, proc(t: ^testing.T) {
		it := &engine.g.interp
		sb := strings.builder_make()
		strings.write_string(&sb, "extends Node2D\n")
		Todo :: struct { name: string, places: int }
		todo := make([dynamic]Todo)
		for name in ([]string{"Input", "Physics2D", "Physics3D", "Audio", "Locale", "Game", "Nuvia", "Save", "Flux", "Konsole"}) {
			o := it.globals[name].value.(^ks.Native)
			for m in o.vt.class.methods {
				if m.name == "quit" { continue }
				for n in m.least ..= min(m.more ? m.least + 2 : len(m.params), 5) {
					f := fmt.aprintf("%s_%s%d", name, m.name, n)
					write_func(&sb, f, "return ", fmt.tprintf("%s.%s", name, m.name), n)
					append(&todo, Todo{f, n})
				}
			}
			for p in o.vt.class.props {
				f := fmt.aprintf("%s_%s", name, p.name)
				fmt.sbprintf(&sb, "func see_%s():\n    return %s.%s\nfunc put_%s(a):\n    %s.%s = a\n    return %s.%s\n", f, name, p.name, f, name, p.name, name, p.name)
				append(&todo, Todo{fmt.aprintf("see_%s", f), 0}, Todo{fmt.aprintf("put_%s", f), 1})
			}
		}
		y, ok := nonsense_script(t, "nonsense_objects.ks", strings.to_string(sb))
		if !ok { return }
		rest := 0.0
		rand.reset(1)
		for x in todo {
			try_all(&y, x.name, x.places)
			engine.step(1.0 / 60, &rest)
			engine.g.speed, engine.g.game_paused = 1, false
		}
		nothing_was_long(t, y.slowest, y.slow)
	})
}
