package tests

import "core:fmt"
import "core:odin/tokenizer"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:testing"
import "../src/engine"

// Every text of the editor is in src/editor/lang/editor.nlf, in each of its languages, and nothing else is.

@(private = "file")
SOURCES :: #directory + "/../src"

// Calls whose texts are translated: which argument they are in, or -1 = all.
@(private = "file")
CALLS := []struct{ name: string, argument: int }{{"T", -1}, {"set_status", 0}, {"log_event", 1}, {"panel_window", 1}, {"buttons", 1}}

// Tables: how many of the texts of each row, from the first one, are translated.
@(private = "file")
TABLES := []struct{ name: string, first: int }{{"COMMANDS", 1}, {"DIALOGS", 2}, {"QUESTIONS", 9}, {"SECTIONS", 99}, {"NODE_MENU", 1}, {"node_info", 1}, {"ACCENTS", 1}}

// What is given a name: `label = "Position"`.
@(private = "file")
NAMED := []string{"label", "title", "choose", "format"}

// What is given a list of them: `seen = {"Dark", "Light"}`.
@(private = "file")
LISTS := []string{"seen"}

@(private = "file")
Text :: struct { text, place: string }

@(private = "file")
is_one_of :: proc(name: string, list: []string) -> bool { return slice.contains(list, name) }

// Something to translate: a word, and not only the places of what is written in it.
@(private = "file")
has_words :: proc(s: string) -> bool {
	letters := 0
	for i := 0; i < len(s); i += 1 {
		if s[i] == '%' {
			for i < len(s) - 1 && strings.index_byte("sdfvqxcg%", s[i + 1]) < 0 { i += 1 }
			i += 1
			letters = 0
			continue
		}
		letters = (s[i] | 0x20 >= 'a' && s[i] | 0x20 <= 'z') ? letters + 1 : 0
		if letters == 2 { return true }
	}
	return false
}

// The places of a format, in order: "%s of %d" is "%s %d ". And "100 %" has none.
@(private = "file")
places :: proc(s: string) -> string {
	sb := strings.builder_make(context.temp_allocator)
	for i := 0; i < len(s); i += 1 {
		if s[i] != '%' { continue }
		from := i
		i += 1
		for i < len(s) && strings.index_byte("0123456789.+-[]", s[i]) >= 0 { i += 1 }
		if i < len(s) && strings.index_byte("sdfvqxcg%", s[i]) >= 0 { fmt.sbprint(&sb, s[from:i + 1], "") }
	}
	return strings.to_string(sb)
}

@(private = "file")
tokens_of :: proc(path: string) -> []tokenizer.Token {
	data, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil { return nil }
	out := make([dynamic]tokenizer.Token, context.temp_allocator)
	tk: tokenizer.Tokenizer
	tokenizer.init(&tk, string(data), path)
	for {
		tok := tokenizer.scan(&tk)
		if tok.kind == .EOF { return out[:] }
		append(&out, tok)
	}
}

@(private = "file")
sources_of :: proc(dir: string) -> []string {
	out := make([dynamic]string, context.temp_allocator)
	files, err := os.read_all_directory_by_path(dir, context.temp_allocator)
	if err != nil { return nil }
	for f in files { if strings.has_suffix(f.name, ".odin") { append(&out, f.fullpath) } }
	return out[:]
}

@(private = "file")
texts_of :: proc(path: string, out: ^[dynamic]Text) {
	toks := tokens_of(path)
	add :: proc(out: ^[dynamic]Text, tok: tokenizer.Token) {
		text, _, bad := strconv.unquote_string(tok.text, context.temp_allocator)
		if bad == nil && has_words(text) { append(out, Text{text, fmt.tprintf("%s:%d", tok.pos.file[strings.last_index_any(tok.pos.file, "/\\") + 1:], tok.pos.line)}) }
	}
	kind :: proc(toks: []tokenizer.Token, i: int) -> tokenizer.Token_Kind { return i >= 0 && i < len(toks) ? toks[i].kind : .Invalid }
	for tok, i in toks {
		if tok.kind != .Ident { continue }
		if kind(toks, i + 1) == .Eq && kind(toks, i + 2) == .String && is_one_of(tok.text, NAMED) { add(out, toks[i + 2]) }
		if kind(toks, i + 1) == .Eq && kind(toks, i + 2) == .Open_Brace && is_one_of(tok.text, LISTS) {
			for t in toks[i + 3:] { if t.kind == .Close_Brace { break }; if t.kind == .String { add(out, t) } }
		}
		for call in CALLS {
			if tok.text != call.name || kind(toks, i + 1) != .Open_Paren || kind(toks, i - 1) == .Period { continue }
			depth, argument, found := 0, 0, len(out)
			inside: for t in toks[i + 1:] {
				if t.text == "NO_TITLE" { resize(out, found); break } // the name of a window that nobody sees
				#partial switch t.kind {
				case .Open_Paren, .Open_Bracket, .Open_Brace: depth += 1
				case .Close_Paren, .Close_Bracket, .Close_Brace:
					depth -= 1
					if depth == 0 { break inside }
				case .Comma: if depth == 1 { argument += 1 }
				case .String: if call.argument < 0 || argument == call.argument { add(out, t) }
				}
			}
		}
		for table in TABLES {
			if tok.text != table.name || kind(toks, i + 1) != .Colon { continue }
			seen: [16]int // how many texts of the row, for each depth
			depth := 0
			rows: for t, j in toks[i + 1:] {
				#partial switch t.kind {
				case .Open_Brace: depth += 1; seen[depth] = 0
				case .Close_Brace:
					depth -= 1
					if depth == 0 && kind(toks, i + 1 + j + 1) != .Open_Brace { break rows }
				case .String:
					if seen[depth] < table.first { add(out, t) }
					seen[depth] += 1
				}
			}
		}
	}
}

@(test)
the_editor_is_whole_in_every_language :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	data, err := os.read_entire_file(SOURCES + "/editor/lang/editor.nlf", context.allocator)
	testing.expect(t, err == nil, "cannot read editor.nlf")
	warnings := make([dynamic]string)
	table := engine.nlf_parse(string(data), "editor.nlf", &warnings)
	for w in warnings { testing.expectf(t, false, "%s", w) }

	texts := make([dynamic]Text)
	for path in sources_of(SOURCES + "/editor") { texts_of(path, &texts) }
	testing.expectf(t, len(texts) > 600, "only %d texts were found", len(texts))
	told := make(map[string]bool)
	for x in texts {
		if x.text in told || engine.nlf_find(table, x.text) != nil { continue }
		told[x.text] = true
		testing.expectf(t, false, "%s: %q is not in editor.nlf", x.place, x.text)
	}

	written := make(map[string]bool) // some come from the engine: why a table cannot be read
	for dir in ([]string{SOURCES + "/editor", SOURCES + "/engine"}) {
		for path in sources_of(dir) {
			for tok in tokens_of(path) { if tok.kind == .String { if s, _, bad := strconv.unquote_string(tok.text); bad == nil { written[s] = true } } }
		}
	}
	for e in table.entries {
		testing.expectf(t, e.key in written, "%q is in editor.nlf, and nobody says it any more", e.key)
		for code in table.languages {
			if code == "en" { continue }
			value := e.values[code]
			testing.expectf(t, value != "", "%q is not in %s", e.key, code)
			testing.expectf(t, value == "" || places(value) == places(e.key), "%q does not have the same places in %s: %q", e.key, code, value)
		}
	}
}
