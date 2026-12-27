package tests

import "core:strings"
import "core:testing"
import "../src/editor"
import "../src/engine"
import ks "../src/kscript"

// Whatever the engine has, the editor explains: each property, method and member of a global object has its card, and what the
// card says about its arguments is true.
@(test)
everything_has_a_help_card :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		cards := make(map[string]editor.Doc_Entry, context.temp_allocator)
		for e in editor.doc_all() {
			testing.expectf(t, e.name != "" && e.sig != "" && e.desc != "" && e.example != "", "the card of %q is not complete", e.name)
			testing.expectf(t, e.name not_in cards, "there are two cards for %q", e.name)
			cards[e.name] = e
		}
		rows := 0
		for line in strings.split_lines(editor.DOC_TABLE, context.temp_allocator) {
			if line == "" { continue }
			rows += 1
			testing.expectf(t, strings.count(line, "|") == 3, "this card does not have four parts: %s", line)
		}
		testing.expect(t, rows > 200)

		for p in engine.PROPS { testing.expectf(t, p.name in cards, "the property %s has no card", p.name) }

		// "slice(from, to = end) -> Array": 2
		arguments :: proc(sig, name: string) -> (count: int, found, more: bool) {
			at := strings.index(sig, strings.concatenate({name, "("}, context.temp_allocator))
			if at < 0 { return }
			inside := sig[at + len(name) + 1:]
			inside = inside[:strings.index_byte(inside, ')')]
			if strings.trim_space(inside) == "" { return 0, true, false }
			return strings.count(inside, ",") + 1, true, strings.contains(inside, "...")
		}
		engine.find_node_method(.Node, "") // works out what each method takes
		for m in engine.NODE_METHODS {
			name := m.host.name
			card, has := cards[name]
			if !testing.expectf(t, has, "the method %s has no card", name) { continue }
			n, found, _ := arguments(card.sig, name)
			fits := false
			for other in engine.NODE_METHODS { fits ||= other.host.name == name && n >= other.host.least && n <= len(other.host.params) }
			testing.expectf(t, !found || fits, "the card of %s says %s, and it is %s", name, card.sig, m.host.use)
		}
		for name, global in engine.g.interp.globals {
			object, is_object := global.value.(^ks.Native)
			if !is_object { testing.expectf(t, name in cards, "%s has no card", name); continue }
			if _, is_kind := engine.node_kind_from_name(name); is_kind { continue }
			names := make([dynamic]string, context.temp_allocator)
			object.vt.names(object, &names)
			for member in names {
				full := strings.concatenate({name, ".", member}, context.temp_allocator)
				card, has := cards[full]
				if !testing.expectf(t, has, "%s has no card", full) { continue }
				if m := ks.find_method(object.vt.class.methods, member); m != nil {
					n, found, more := arguments(card.sig, full)
					testing.expectf(t, !found || more || (n >= m.least && n <= len(m.params)), "the card of %s says %s, and it is %s", full, card.sig, m.use)
				}
			}
		}
	})
}
