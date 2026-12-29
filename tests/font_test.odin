package tests

import "core:fmt"
import "core:math/rand"
import "core:mem"
import "core:slice"
import "core:strings"
import "core:testing"
import tt "vendor:stb/truetype"
import "../src/engine"

@(private = "file")
LANGUAGES :: "examples/languages" // it brings fonts

// A game with these fallback fonts.
@(private = "file")
fallbacks :: proc(paths: ..string) {
	engine.g.project.font_fallback = slice.clone(paths)
	engine.i18n.version += 1
}

@(private = "file")
width :: proc(font: ^engine.Font, text: string) -> f32 { return engine.layout_text(font, text, .Left, 0).size.x }

// What does not fit goes on in the next line, by whole words; nothing is lost but the spaces where it is cut.
@(test)
lines_that_go_on :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		engine.vfs_mount_dir(LANGUAGES)
		lines :: proc(f: ^engine.Font, text: string, room: f32) -> int { return int(engine.layout_text(f, text, .Left, room, wrap = true).size.y / f.line_h + 0.5) }
		for path in ([]string{"", "fonts/NotoSans.ttf", "fonts/NotoSansJP.ttf"}) {
			f := engine.get_font(path, 20)
			text := "one two three four"
			room := width(f, "one two") + 0.5
			testing.expect_value(t, lines(f, text, 1000), 1)
			testing.expect_value(t, lines(f, text, 0), 1) // without a box there is nothing to go by
			testing.expect_value(t, lines(f, text, max(room, width(f, "three") + 0.5)), 3)
			testing.expect_value(t, lines(f, "one\n\ntwo\n", room), 4)
			testing.expect_value(t, lines(f, "", room), 1)
			all := len(engine.layout_text(f, text, .Left, 0).glyphs)
			for i in 1 ..= 60 { // whatever the width is, all its letters are there, and none out of the box unless it is alone in its line
				l := engine.layout_text(f, text, .Left, f32(i) * 4, wrap = true)
				testing.expect_value(t, len(l.glyphs), all)
				for q in l.glyphs { testing.expectf(t, i < 5 || q.p1.x <= f32(i) * 4 + 2, "%s %v: %v", path, i * 4, q.p1.x) }
			}
		}
		// a writing without spaces is cut anywhere, but no line begins with the sign that ends a sentence
		f := engine.get_font("fonts/NotoSansJP.ttf", 20)
		testing.expect_value(t, lines(f, "日本語。日本語。", width(f, "日本語") + 1), 3) // 日本, 語。日, 本語。
		testing.expect_value(t, lines(f, "日本語日本語", width(f, "日本語") + 1), 2)
	})
}

// A text that a game makes longer in every frame. Each line only looks at what may fit in it: when it looked at all the rest, this took more
// memory than a computer has. So here it only has some, and no more: if it asks for too much, letters are missing, and nothing else happens.
@(test)
a_text_that_grows :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		engine.vfs_mount_dir(LANGUAGES)
		ROOM :: 32 << 20
		some := make([]byte, ROOM)
		defer delete(some)
		for path in ([]string{"", "fonts/NotoSans.ttf"}) {
			f := engine.get_font(path, 20)
			box := width(f, "xxxxxxxxxx") + 0.5
			for word in ([]string{"x", "xxxx "}) {
				text := strings.repeat(word, 10_000 / len(word))
				defer delete(text)
				arena: mem.Arena
				mem.arena_init(&arena, some)
				context.temp_allocator = mem.arena_allocator(&arena)
				l := engine.layout_text(f, text, .Left, box, wrap = true)
				testing.expect_value(t, int(l.size.y / f.line_h + 0.5), 1000)
				testing.expectf(t, arena.peak_used < ROOM * 3 / 4, "'%s': %d MB", path, arena.peak_used >> 20)
			}
		}
	})
}

@(test)
letters_without_a_font :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		fallbacks()
		f := engine.get_font("", 20)
		testing.expect(t, f.builtin)
		question := engine.layout_text(f, "?", .Left, 0)
		same_as_question :: proc(a, b: engine.Text_Layout) -> bool {
			if len(a.glyphs) != len(b.glyphs) { return false }
			for q, i in a.glyphs { if q != b.glyphs[i] { return false } }
			return true
		}
		for r in "áéíóúüñÁÉÍÓÚÜÑ¿¡çÇàèìòùâêîôûäëïöãõåßæœ…«»“”‘’–—·•°×÷€£" + "ąćęłńóśźżĄĆĘŁŃÓŚŹŻčďěňřšťůžČĎĚŇŘŠŤŮŽőűŐŰğışİĞŞāēīūģķļņșțăȘȚĂđĐøØ" {
			l := engine.layout_text(f, fmt.tprint(r), .Left, 0)
			testing.expectf(t, len(l.glyphs) > 0 && !same_as_question(l, question), "the built-in letters do not have %v", r)
		}
		testing.expect(t, same_as_question(engine.layout_text(f, "日", .Left, 0), question))
		testing.expect_value(t, len(engine.layout_text(f, " \u00A0\t", .Left, 0).glyphs), 0)
		testing.expect_value(t, width(f, "a\u200Bb\r"), width(f, "ab")) // nothing to see there
		testing.expect_value(t, what_it_said(), "")
	})
}

@(test)
lines_of_text :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		engine.vfs_mount_dir(LANGUAGES)
		fallbacks()
		for path in ([]string{"", "fonts/NotoSans.ttf"}) {
			f := engine.get_font(path, 20)
			testing.expect_value(t, f, engine.get_font(path, 20))
			testing.expect_value(t, f.builtin, path == "")
			Case :: struct { text: string, lines: f32 }
			for c in ([]Case{{"", 1}, {"one", 1}, {"one\n", 2}, {"one\ntwo", 2}, {"\n\n", 3}}) {
				testing.expect_value(t, engine.layout_text(f, c.text, .Left, 0).size.y, f.line_h * c.lines)
			}
			testing.expect_value(t, width(f, "one\r\ntwo"), max(width(f, "one"), width(f, "two")))
			testing.expect_value(t, width(f, "one three\ntwo"), engine.line_width(f, "one three"))
			w := engine.line_width(f, "two")
			left  := engine.layout_text(f, "two", .Left, 200)
			mid   := engine.layout_text(f, "two", .Center, 200)
			right := engine.layout_text(f, "two", .Right, 200)
			testing.expect_value(t, mid.size.x, 200)
			testing.expect(t, abs(mid.glyphs[0].p0.x - left.glyphs[0].p0.x - (200 - w) / 2) <= 1)
			testing.expect(t, abs(right.glyphs[0].p0.x - left.glyphs[0].p0.x - (200 - w)) <= 1)
		}
		testing.expect_value(t, what_it_said(), "")
	})
}

@(test)
letters_from_the_fallback_fonts :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		engine.vfs_mount_dir(LANGUAGES)
		SOME :: "abc 日本語"
		fallbacks()
		f := engine.get_font("fonts/NotoSans.ttf", 24)
		without := width(f, SOME)
		fallbacks("fonts/NotoSansJP.ttf")
		with := width(f, SOME)
		testing.expectf(t, with > without, "%v and %v", with, without) // three "?" are narrower
		testing.expect_value(t, len(f.faces), 2)
		fallbacks()
		testing.expect_value(t, width(f, SOME), without)

		// text without a font of its own
		plain := engine.get_font("", 24)
		testing.expect(t, width(plain, SOME) != with)
		fallbacks("fonts/NotoSansJP.ttf")
		testing.expect_value(t, len(engine.layout_text(plain, "日本語", .Left, 0).glyphs), 3)
		// all the sizes share the file
		testing.expect_value(t, engine.get_font("fonts/NotoSansJP.ttf", 40).faces[0].file, engine.get_font("fonts/NotoSansJP.ttf", 60).faces[0].file)
		testing.expect_value(t, what_it_said(), "")

		// a fallback that is not there is told, and the text is written as well as possible
		fallbacks("fonts/lost.ttf")
		testing.expect(t, width(plain, SOME) > 0)
		said := what_it_said()
		testing.expectf(t, strings.contains(said, "the font fonts/lost.ttf cannot be read: it is not there"), "%s", said)
		testing.expect(t, width(f, SOME) > 0)
		testing.expect(t, engine.get_font("fonts/lost.ttf", 20).builtin)
	})
}

// Nothing a file has can bring the game down.
@(test)
damaged_fonts :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		good, ok := engine.read_file(LANGUAGES + "/fonts/NotoSansHebrew.ttf")
		if !testing.expect(t, ok) { return }
		use :: proc(data: []byte, draw := true) -> string {
			f := engine.Font_File{data = data}
			if problem := engine.font_start(&f); problem != "" { return problem }
			scale := tt.ScaleForPixelHeight(&f.info, 20)
			for r in "Hola אבג שלום 日" {
				n := engine.glyph_of(&f, r)
				if draw { engine.glyph_picture(&f, n, scale) } else { engine.outline_fits(&f, int(n)) }
			}
			return ""
		}
		testing.expect_value(t, use(good), "")
		for n in 0 ..< 200 { // cut short
			cut := make([]byte, len(good) * n / 200)
			defer delete(cut)
			copy(cut, good)
			testing.expectf(t, use(cut) != "", "the first %d bytes of %d are taken as a font", len(cut), len(good))
		}
		testing.expect(t, strings.contains(use(transmute([]byte)string("wOF2 and what follows")), "web"))
		testing.expect(t, use(transmute([]byte)string("version https://git-lfs.github.com/spec/v1")) != "")
		rand.reset(7)
		for _ in 0 ..< 400 { // with wrong numbers in the tables that say where things are
			bad := make([]byte, len(good))
			defer delete(bad)
			copy(bad, good)
			for _ in 0 ..< 1 + rand.int_max(4) { bad[rand.int_max(rand.int_max(4) == 0 ? len(bad) : 400)] = u8(rand.int_max(256)) }
			use(bad, draw = false) // lines that make no sense can still be too much for stb_truetype
		}
	})
}

// When there is no room for more letters, everything is forgotten and the ones that are needed are drawn again.
@(test)
sheets_full_of_letters :: proc(t: ^testing.T) {
	with_game(t, proc(t: ^testing.T) {
		engine.vfs_mount_dir(LANGUAGES)
		fallbacks()
		fonts := &engine.g.fonts
		f := engine.get_font("fonts/NotoSansJP.ttf", 100)
		r := rune('一')
		for frames := 0; frames < 200 && !fonts.full; frames += 1 {
			for _ in 0 ..< 20 { engine.line_width(f, fmt.tprint(r)); r += 1 }
		}
		testing.expect(t, fonts.full)
		testing.expect_value(t, len(fonts.sheets), engine.SHEETS)
		engine.fonts_tidy()
		testing.expect(t, !fonts.full && len(fonts.rows) == 0)
		l := engine.layout_text(f, "日本語", .Left, 0)
		testing.expect_value(t, len(l.glyphs), 3)
		// no two letters share a place
		many := engine.layout_text(f, "Un texto con muchas letras distintas: ABCDEFGHIJKLMNÑOPQRSTUVWXYZ 0123456789", .Left, 0)
		seen := make(map[engine.Vec2]engine.Glyph, context.temp_allocator)
		for q in many.glyphs {
			if other, known := seen[q.uv0]; known && other.tex == q.tex { testing.expect(t, other.uv1 == q.uv1); continue }
			for _, o in seen { if o.tex == q.tex { testing.expect(t, q.uv1.x < o.uv0.x || o.uv1.x < q.uv0.x || q.uv1.y < o.uv0.y || o.uv1.y < q.uv0.y) } }
			seen[q.uv0] = q
		}
		testing.expect(t, len(seen) > 40)
	})
}
