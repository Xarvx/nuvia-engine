package editor

import "core:fmt"
import "core:strings"
import "../engine"
import ks "../kscript"

// Who names what a script declares, and another name for it in all those places (F2): in its own script, in the others, and in the scenes
// that give it a value. What each name of a script is, the language says (ks.names_said). Of what comes after a dot it may not be known
// before playing whose it is: those places are asked about.

@(private = "file")
Named :: struct {
	file: string,
	open: bool, // it is the scene as it is in the editor, and not as its file has it
	at:   int,  // the byte of its text where the name begins
	sure: bool,
}

@(private = "file")
Named_Text :: struct { file: string, open: bool, text: string }

// All about one name. Everything is in the temp allocator.
@(private = "file")
Naming :: struct {
	path, name: string,
	of:      int,  // where it is declared, in the text of that script
	local:   bool, // it is a variable of a function: nobody else sees it
	places:  [dynamic]Named,
	texts:   [dynamic]Named_Text, // the ones that have any
	problem: string,              // something that has to be put right first
	// only while it is looked for:
	files:  map[string]string,           // what each script and each scene says
	scenes: map[string]^Node,            // the scenes that had to be looked into
	outer:  []Outer,                     // the ones that are not inside another
	owners: map[string][dynamic]^Node,   // the nodes that have each script, in the outer ones that were looked into
}

// A scene that no other has inside, and the scripts that its nodes have, also the ones of the scenes in it.
@(private = "file")
Outer :: struct { path: string, scripts: map[string]bool, looked: bool }

Renaming :: struct { path, name, new: string, nth: int } // what is going to have another name: the nth of the names of a script
rn: Renaming

// What is declared of a script is under the cursor?
@(private = "file")
name_here :: proc(d: ^Doc) -> (path, name: string, nth: int, ok: bool) {
	src := doc_text(d)
	said, err := ks.names_said(src, d.path, context.temp_allocator)
	if err != "" { set_status("This has to be put right first: %s", err); return }
	at := byte_of(src, d.cy, d.cx)
	for s in said {
		if at < s.at || at > s.at + len(s.name) { continue }
		path, name = d.path, s.name
		of := s.of
		if of < 0 && s.dot { // of another script
			if f, found := find_at(d, d.cy, d.cx - (at == s.at + len(s.name) ? 1 : 0)); found && f.path != "" {
				path = f.path
				src = strings.join(script_lines(path), "\n", context.temp_allocator)
				said, err = ks.names_said(src, path, context.temp_allocator)
				if err != "" { set_status("This has to be put right first: %s", err); return }
				of = byte_of(src, f.decl.line, f.decl.at)
			}
		}
		if e, found := doc_lookup(name, ""); found && strings.has_prefix(e.sig, "func ") && strings.has_prefix(name, "_") { set_status("The engine calls %s by that name", name); return }
		for other, i in said { if of > 0 && other.at == of { return path, name, i, true } }
	}
	set_status("There is no name of a script here: put the cursor on a variable, a function or a signal")
	return
}

// F2
rename_open :: proc(d: ^Doc) {
	path, name, nth, ok := name_here(d)
	if !ok { return }
	engine.set_text(&rn.path, path)
	engine.set_text(&rn.name, name)
	rn.nth = nth
	open_name_dialog(.Rename_Name, initial = name)
}

// Shift+F12
name_uses_open :: proc(d: ^Doc) {
	path, name, nth, ok := name_here(d)
	if !ok || !save_all_docs() { return }
	commit_if_idle_now()
	n := name_places(path, name, nth)
	if n.problem != "" { set_status("This has to be put right first: %s", n.problem); return }
	name_uses(&n, all = true)
}

@(private = "file")
name_uses :: proc(n: ^Naming, all: bool) {
	uses := make([dynamic]Use, context.temp_allocator)
	for p in n.places {
		if p.open || (p.sure && !all) { continue }
		text := text_of(n, p)
		start := strings.last_index_byte(text[:p.at], '\n') + 1
		end := strings.index_byte(text[p.at:], '\n')
		append(&uses, Use{p.file, strings.count(text[:p.at], "\n") + 1, strings.trim_space(end < 0 ? text[start:] : text[start:p.at + end])})
	}
	pick_uses("file_uses", fmt.tprintf(T("Who uses %s"), n.name), uses[:])
}

// The new name, once written. false = it cannot be that one, and the status says why.
rename_to :: proc(written: string) -> bool {
	new := strings.trim_space(written)
	if new == rn.name { return true }
	if !ks.is_name(new) { set_status("'%s' cannot be a name in a script", new); return false }
	if !save_all_docs() { return false }
	commit_if_idle_now()
	n := name_places(rn.path, rn.name, rn.nth)
	if n.problem != "" { set_status("This has to be put right first: %s", n.problem); return false }
	if kind := script_kind(n.path); !n.local && (engine.find_prop(kind, new) != nil || engine.find_node_method(kind, new) != nil) { set_status("'%s' is already something of %s", new, engine.NODE_KIND_NAMES[kind]); return false }
	sure, maybe := 0, 0
	for p in n.places { if !p.sure { maybe += 1 } else if !p.open { sure += 1 } }
	for all in ([]bool{false, true}) { if taken := all && maybe == 0 ? "" : name_taken(&n, new, all); taken != "" { set_status("'%s' already means something else in %s", new, taken); return false } }
	if maybe == 0 { rename_do(&n, new, true); return true }
	engine.set_text(&rn.new, new)
	ask(.Rename, fmt.tprintf(T("%d places name it for sure. %d more say .%s of something that is not known before playing."), sure, maybe, n.name))
	return true
}

// What was answered about the places that are not sure: 0 = they stay, 1 = they too, 2 = to see them.
rename_answered :: proc(answer: int) {
	if !save_all_docs() { return }
	n := name_places(rn.path, rn.name, rn.nth)
	if n.problem != "" { set_status("This has to be put right first: %s", n.problem); return }
	if answer == 2 { name_uses(&n, all = false) } else { rename_do(&n, rn.new, answer == 1) }
}

@(private = "file")
rename_do :: proc(n: ^Naming, new: string, all: bool) {
	places := 0
	for t in n.texts {
		text, count := renamed(n, t, new, all)
		if count == 0 { continue }
		if t.open { scene_set_text(text); continue }
		if file_set_text(t.file, text) { places += count }
	}
	engine.scenes_refresh()
	set_status("%s is now %s, in %d places", n.name, new, places)
}

// Another text for a file of the project, also where the editor has it open.
file_set_text :: proc(rel, text: string) -> bool {
	if !engine.write_file_whole(project_path(rel), transmute([]byte)text) { set_status("ERROR: could not save %s", rel); return false }
	if d := find_doc(rel); d != nil { doc_set_again(d, text) }
	return true
}

// The open scene says that now, and it can be undone.
scene_set_text :: proc(text: string) {
	saved := !ed.dirty
	history_step(&ed.history, text)
	engine.scenes_refresh()
	restore_scene(ed.history.now)
	if saved { scene_is_saved() }
}

// ---------------- where it is ----------------

@(private = "file")
name_places :: proc(path, name: string, nth: int) -> (n: Naming) {
	n = Naming{path = path, name = name}
	n.places.allocator, n.texts.allocator = context.temp_allocator, context.temp_allocator
	n.files.allocator, n.scenes.allocator, n.owners.allocator = context.temp_allocator, context.temp_allocator, context.temp_allocator
	defer { // now: nobody but this knows of those nodes, and the GC would take them
		for _, root in n.scenes { if root != nil { engine.node_destroy(root) } }
		n.scenes, n.owners, n.outer = nil, nil, nil
	}
	engine.scripts_once(true)
	defer engine.scripts_once(false)
	for f in ed.files {
		if sort := file_sort(f); sort != .Script && sort != .Scene { continue }
		data, _ := engine.read_file(project_path(f), context.temp_allocator)
		n.files[f] = string(data)
	}
	src := n.files[path]
	said, err := ks.names_said(src, path, context.temp_allocator)
	if err != "" { n.problem = err; return }
	if nth >= len(said) || said[nth].name != name || said[nth].of != said[nth].at { n.problem = path; return } // it is another text now
	n.of, n.local = said[nth].at, said[nth].own

	name_in_script(&n, path, src, said)
	if n.local { return }
	for f in ed.files {
		text := n.files[f]
		if f == path || word_in(text, name, 0) < 0 { continue }
		if file_sort(f) == .Scene { name_in_scene(&n, f, false, text, scene_look(&n, f)); continue }
		if said, err = ks.names_said(text, f, context.temp_allocator); err != "" { n.problem = err; return }
		name_in_script(&n, f, text, said)
	}
	if ed.scene_path != "" && word_in(ed.history.now, name, 0) >= 0 { name_in_scene(&n, ed.scene_path, true, ed.history.now, scene_root()) }
	return
}

@(private = "file")
scene_look :: proc(n: ^Naming, path: string) -> ^Node {
	if root, looked := n.scenes[path]; looked { return root }
	root, _ := engine.parse_scene(n.files[path], path)
	n.scenes[path] = root
	return root
}

@(private = "file")
add_place :: proc(n: ^Naming, file, text: string, at: int, sure: bool, open := false) {
	append(&n.places, Named{file, open, at, sure})
	if last := len(n.texts); last == 0 || n.texts[last - 1].file != file || n.texts[last - 1].open != open { append(&n.texts, Named_Text{file, open, text}) }
}

@(private = "file")
name_in_script :: proc(n: ^Naming, path, src: string, said: []ks.Said) {
	own := path == n.path
	notes, below := 0, 0 // what the `##` over it say
	if own {
		below = strings.last_index_byte(src[:n.of], '\n') + 1
		for notes = below; notes > 0; {
			before := strings.last_index_byte(src[:notes - 1], '\n') + 1
			if !strings.has_prefix(strings.trim_space(src[before:notes]), "##") { break }
			notes = before
		}
	}
	s := Scope{path = path, kind = script_kind(path)}
	defer if s.doc != nil { doc_free(s.doc) }
	owners: []^Node
	at := 0
	for at = word_in(src, n.name, at); at >= 0; at = word_in(src, n.name, at + 1) {
		nth := -1
		for x, i in said { if x.at == at { nth = i; break } }
		if (at >= notes && at < below) || (nth >= 0 && own && said[nth].of == n.of) { add_place(n, path, src, at, true); continue }
		if n.local || (nth >= 0 && (!said[nth].dot || said[nth].of >= 0)) { continue }
		if s.doc == nil { s.doc = doc_new(path, src); owners = owners_of(n, path) }
		start := strings.last_index_byte(src[:at], '\n') + 1
		s.y = strings.count(src[:start], "\n")
		value := nth >= 0 ? strings.trim_suffix(strings.trim_right_space(src[start:at]), ".") : property_of(s, src, at, len(n.name))
		if value == "" && nth < 0 { continue } // it is in a comment, or in some text
		if is, sure := whose(n, s, owners, value, src, said); is { add_place(n, path, src, at, sure) }
	}
}

// Game.tween($Player, "speed", 3, 1): of what is it the name, when it is a text? "" = it is not one of these.
@(private = "file")
property_of :: proc(s: Scope, src: string, at, size: int) -> string {
	if at == 0 || at + size >= len(src) || (src[at - 1] != '"' && src[at - 1] != '\'') || src[at + size] != src[at - 1] { return "" }
	depth, comma := 0, -1
	for end := at - 1; end >= 0; { // the parenthesis may be some lines above
		start := strings.last_index_byte(src[:end], '\n') + 1
		line := src[start:end]
		end = start - 1
		pieces := pieces_of(line)
		#reverse for p, i in pieces {
			if p.kind == .Comment && start + p.to == at - 1 { return "" }
			if p.kind != .Sign { continue }
			switch line[p.from] {
			case ')', ']', '}': depth += 1
			case ',': if depth == 0 { if comma >= 0 { return "" }; comma = start + p.from } // it is the third one, or more
			case '(', '[', '{':
				depth -= 1
				if depth >= 0 { continue }
				if comma < 0 || i == 0 || pieces[i - 1].kind != .Name { return "" }
				args := strings.split(use_of(s, line, pieces[:i - 1], line[pieces[i - 1].from:pieces[i - 1].to]), ",", context.temp_allocator)
				return len(args) > 1 && strings.contains(args[1], "property") ? strings.trim_space(src[start + p.to:comma]) : ""
			}
		}
	}
	return ""
}

// The nodes that have a script in the scenes of the project. A scene that is inside another is looked at there, which is where its
// nodes have something around.
@(private = "file")
owners_of :: proc(n: ^Naming, path: string) -> []^Node {
	collect :: proc(n: ^Naming, at: ^Node) {
		if at.script_path != "" {
			if at.script_path not_in n.owners { n.owners[at.script_path] = make([dynamic]^Node, context.temp_allocator) }
			append(&n.owners[at.script_path], at)
		}
		for c in at.children { collect(n, c) }
	}
	if n.outer == nil { n.outer = outer_scenes(n) }
	for &o in n.outer {
		if o.looked || path not_in o.scripts { continue }
		o.looked = true
		if root := o.path == ed.scene_path ? scene_root() : scene_look(n, o.path); root != nil { collect(n, root) }
	}
	return n.owners[path][:]
}

@(private = "file")
outer_scenes :: proc(n: ^Naming) -> []Outer {
	context.allocator = context.temp_allocator
	Has :: struct { scripts, scenes: [dynamic]string }
	all: map[string]Has
	inner: map[string]bool
	for f, saved in n.files {
		if file_sort(f) != .Scene { continue }
		has: Has
		text := f == ed.scene_path ? ed.history.now : saved
		for line in strings.split_lines_iterator(&text) {
			say := strings.trim_space(line)
			if strings.has_prefix(say, "[") {
				end := strings.index_byte(say, ']')
				if end < 0 || file_sort(say[1:end]) != .Scene { continue }
				scene := engine.normalize_path(say[1:end])
				append(&has.scenes, scene)
				if scene != f { inner[scene] = true }
			} else if eq := strings.index_byte(say, '='); eq > 0 && strings.has_suffix(strings.trim_space(say[:eq]), "script") {
				append(&has.scripts, engine.normalize_path(strings.trim(say[eq + 1:], " \"'")))
			}
		}
		all[f] = has
	}
	into :: proc(all: map[string]Has, scene: string, o: ^Outer, seen: ^map[string]bool) {
		if scene in seen^ { return }
		seen[scene] = true
		has := all[scene]
		for s in has.scripts { o.scripts[s] = true }
		for s in has.scenes { into(all, s, o, seen) }
	}
	out: [dynamic]Outer
	for f in ed.files {
		if f not_in all || f in inner { continue }
		o := Outer{path = f}
		seen: map[string]bool
		into(all, f, &o, &seen)
		append(&out, o)
	}
	return out[:]
}

// Is it of that value, which is a piece of `src`? sure = there is no doubt.
@(private = "file")
whose :: proc(n: ^Naming, at: Scope, owners: []^Node, value, src: string, said: []ks.Said) -> (is, sure: bool) {
	pieces := pieces_of(value)
	first := value_from(value, pieces)
	if first < 0 { return true, false } // it goes on from the line before

	Says :: enum { Nothing, Yes, No }
	look :: proc(n: ^Naming, s: Scope, value: string) -> Says {
		k := known_before(s, value)
		if k.is_node && !k.class && !k.sure { return .Nothing } // some node
		if k.is_node && k.script == n.path { return .Yes }
		return k.type != .Any ? .No : .Nothing
	}
	says: Says
	if len(owners) == 0 { says = look(n, at, value) }
	for o, i in owners {
		now := look(n, {at.path, at.doc, at.y, o, o.kind, true}, value)
		if i > 0 && now != says { says = .Nothing } else { says = now }
		if says == .Nothing { break }
	}
	if says != .Yes { return says == .Nothing, says == .No }

	// what a variable had at first is not what it has later, if somebody gives it another value
	from := int(uintptr(raw_data(value)) - uintptr(raw_data(src))) + pieces[first].from
	for s in said {
		if s.at < from || s.at >= from + len(value) - pieces[first].from || s.of < 0 { continue }
		for other in said { if other.of == s.of && other.set { return true, false } }
	}
	return true, true
}

// `speed = 3` under a node that has the script, or `$Player.speed = 3`.
@(private = "file")
name_in_scene :: proc(n: ^Naming, path: string, open: bool, text: string, root: ^Node) {
	if root == nil { return }
	nodes := engine.scene_nodes_at(text)
	y, last, start := 1, 0, 0
	for at := word_in(text, n.name, 0); at >= 0; at = word_in(text, n.name, at + 1) {
		y += strings.count(text[last:at], "\n")
		last = at
		start = strings.last_index_byte(text[:at], '\n') + 1
		before, after := strings.trim_space(text[start:at]), strings.trim_left_space(text[at + len(n.name):])
		if !strings.has_prefix(after, "=") || (before != "" && !(before[0] == '$' && before[len(before) - 1] == '.')) { continue }
		for len(nodes) > 0 && nodes[0].num < y { nodes = nodes[1:] }
		if len(nodes) == 0 || nodes[0].num != y { continue }
		node := nodes[0].node == "" ? root : engine.node_get(root, nodes[0].node)
		if node != nil && node.script_path == n.path { add_place(n, path, text, at, true, open) }
	}
}

// ---------------- the new text ----------------

@(private = "file")
text_of :: proc(n: ^Naming, p: Named) -> string {
	for t in n.texts { if t.file == p.file && t.open == p.open { return t.text } }
	return ""
}

@(private = "file")
renamed :: proc(n: ^Naming, t: Named_Text, new: string, all: bool) -> (out: string, count: int) {
	places := make([dynamic]int, context.temp_allocator)
	for p in n.places { if p.file == t.file && p.open == t.open && (all || p.sure) { append(&places, p.at) } }
	return replaced(t.text, places[:], len(n.name), new), len(places)
}

// Would any name mean something else with the new one? In which script and line. "" = no.
@(private = "file")
name_taken :: proc(n: ^Naming, new: string, all: bool) -> string {
	nth :: proc(said: []ks.Said, of: int) -> int { for s, i in said { if s.at == of { return i } }; return -1 }
	for t in n.texts {
		if file_sort(t.file) != .Script { continue }
		text, _ := renamed(n, t, new, all)
		before, _ := ks.names_said(t.text, t.file, context.temp_allocator)
		after, err := ks.names_said(text, t.file, context.temp_allocator)
		if err != "" { return err }
		for s, i in after {
			if i >= len(before) || nth(before, before[i].of) != nth(after, s.of) { return fmt.tprintf("%s:%d", t.file, strings.count(text[:s.at], "\n") + 1) }
		}
	}
	return ""
}

// The byte of a text where that place of a line is.
byte_of :: proc(text: string, y, x: int) -> int {
	at := 0
	for _ in 0 ..< y { i := strings.index_byte(text[at:], '\n'); if i < 0 { return len(text) }; at += i + 1 }
	return at + x
}

// Where a whole word is, from there on; -1 = it is not.
word_in :: proc(text, word: string, from: int) -> int {
	for at := from; at < len(text); {
		i := strings.index(text[at:], word)
		if i < 0 { return -1 }
		i += at
		end := i + len(word)
		if (i == 0 || !is_word_byte(text[i - 1])) && (end == len(text) || !is_word_byte(text[end])) { return i }
		at = i + 1
	}
	return -1
}
