package tests

import "base:runtime"
import "core:sync"
import "core:testing"
import "core:strings"
import "../src/engine"

SAMPLE :: `nlf = 1
languages = en, es
[menu.start]
note = Title button
en = Start
es = Iniciar
[shop.coins]
en.one = {n} coin
en.other = {n} coins
es.one = {n} moneda
es.other = {n} monedas
`

@(test)
csv_export_then_import_changes_nothing :: proc(t: ^testing.T) {
	tab := engine.nlf_parse(SAMPLE, "t.nlf")
	csv := engine.nlf_to_csv(tab, ',')
	cells, langs, err := engine.cells_from_csv(csv)
	testing.expect_value(t, err, "")
	testing.expect_value(t, len(langs), 2)
	changes := engine.plan_import(tab, cells[:])
	testing.expect_value(t, len(changes), 0)
}

@(test)
csv_import_reports_new_and_changed :: proc(t: ^testing.T) {
	tab := engine.nlf_parse(SAMPLE, "t.nlf")
	cells, _, err := engine.cells_from_csv("key;form;es;fr\nmenu.start;;Comenzar;Démarrer\nnew.text;;Nuevo;Nouveau\n")
	testing.expect_value(t, err, "")
	changes := engine.plan_import(tab, cells[:])
	changed, new_text, new_cell := 0, 0, 0
	for c in changes {
		switch c.kind {
		case .Changed: changed += 1
		case .New_Text: new_text += 1
		case .New_Cell: new_cell += 1
		}
	}
	testing.expect_value(t, changed, 1)   // es of menu.start
	testing.expect_value(t, new_cell, 1)  // fr of menu.start
	testing.expect_value(t, new_text, 2)  // new.text in es and fr
}

@(test)
json_round_trip :: proc(t: ^testing.T) {
	tab := engine.nlf_parse(SAMPLE, "t.nlf")
	cells, _, err := engine.cells_from_json(engine.nlf_to_json(tab))
	testing.expect_value(t, err, "")
	testing.expect_value(t, len(engine.plan_import(tab, cells[:])), 0)
}

@(test)
missing_key_column_is_an_error :: proc(t: ^testing.T) {
	_, _, err := engine.cells_from_csv("a,b\n1,2\n")
	testing.expect(t, err != "")
}

@(test)
project_inputs_and_autoloads_round_trip :: proc(t: ^testing.T) {
	p := engine.parse_project("name = \"x\"\ninput.jump = Space, Z\ninput.ui_accept = Return\nautoload.Score = score.ks\nautoload.Hub = hub.nscn\nformat = 1\n")
	testing.expect_value(t, len(p.inputs), 2)
	testing.expect_value(t, p.inputs[0].name, "jump")
	testing.expect_value(t, len(p.inputs[0].keys), 2)
	testing.expect_value(t, len(p.autoloads), 2)
	testing.expect_value(t, p.autoloads[1].path, "hub.nscn")
	testing.expect_value(t, p.format, 1)
	with_game(t, proc(t: ^testing.T) {
		for good in ([]string{"Score", "Score_2"}) { testing.expect_value(t, engine.autoload_name_problem(good), "") }
		for bad in ([]string{"2x", "", "a b", "Input", "Sprite2D"}) { testing.expect(t, engine.autoload_name_problem(bad) != "", bad) }
	})
}

SAMPLE_XLSX :: #load("fixtures/sample.xlsx")

@(test)
xlsx_from_excel_style_file :: proc(t: ^testing.T) {
	// shared strings, rich text runs, deflate-compressed entries and an empty column in between
	rows, err := engine.xlsx_to_rows(SAMPLE_XLSX)
	testing.expect_value(t, err, "")
	testing.expect_value(t, len(rows), 2)
	testing.expect_value(t, rows[1][1], "Iniciar & ñ")
	testing.expect_value(t, rows[1][2], "")
	testing.expect_value(t, rows[1][3], "Start")
	cells, langs, e2 := engine.cells_from_xlsx(SAMPLE_XLSX)
	testing.expect_value(t, e2, "")
	testing.expect_value(t, len(langs), 2)
	testing.expect_value(t, len(cells), 2)
}

@(test)
xlsx_round_trip :: proc(t: ^testing.T) {
	tab := engine.nlf_parse(SAMPLE, "t.nlf")
	data := engine.rows_to_xlsx(engine.nlf_rows(tab)[:])
	cells, _, err := engine.cells_from_xlsx(data)
	testing.expect_value(t, err, "")
	testing.expect_value(t, len(engine.plan_import(tab, cells[:])), 0)
	_, _, bad := engine.cells_from_xlsx(transmute([]byte)string("not a zip at all, just text of some length........"))
	testing.expect(t, bad != "")
}

@(test)
po_round_trip_with_plurals :: proc(t: ^testing.T) {
	tab := engine.nlf_parse(SAMPLE, "t.nlf")
	po := engine.nlf_to_po(tab, "es", "en")
	testing.expect(t, strings.contains(po, "msgid_plural"))
	testing.expect(t, strings.contains(po, "msgstr[1] \"{n} monedas\""))
	cells, langs, err := engine.cells_from_po(po, "")
	testing.expect_value(t, err, "")
	testing.expect_value(t, langs[0], "es")
	changes := engine.plan_import(tab, cells[:])
	testing.expect_value(t, len(changes), 0)
}

@(test)
po_russian_plural_forms :: proc(t: ^testing.T) {
	po := "msgid \"\"\nmsgstr \"\"\n\"Language: ru\\n\"\n\nmsgctxt \"coins\"\nmsgid \"{n} coin\"\nmsgid_plural \"{n} coins\"\nmsgstr[0] \"{n} монета\"\nmsgstr[1] \"{n} монеты\"\nmsgstr[2] \"{n} монет\"\n"
	cells, _, err := engine.cells_from_po(po, "")
	testing.expect_value(t, err, "")
	testing.expect_value(t, len(cells), 3)
	testing.expect_value(t, cells[1].form, "few")
	testing.expect_value(t, cells[2].text, "{n} монет")
}

@(test)
test_input_codes :: proc(t: ^testing.T) {
	testing.expect(t, int(engine.input_code("Mouse Left")) == engine.PSEUDO_MOUSE)
	testing.expect(t, int(engine.input_code("mouse right")) == engine.PSEUDO_MOUSE + 1)
	testing.expect(t, int(engine.input_code("Pad A")) == engine.PSEUDO_PAD)
	testing.expect(t, int(engine.input_code("Pad RStick Down")) == engine.PSEUDO_AXIS + 7)
	testing.expect(t, engine.input_code("Space") != .UNKNOWN) // keyboard names still work
	testing.expect(t, engine.input_code("Pad Nope") == .UNKNOWN)
	testing.expect_value(t, engine.input_code_name(engine.input_code("Pad LB")), "Pad LB")
	testing.expect_value(t, engine.input_code_name(engine.input_code("Space")), "Space")
}

@(test)
reviewed_state_roundtrip_and_reset :: proc(t: ^testing.T) {
	src := "nlf = 1\nlanguages = en, es, de\n[a]\nen = Start\nes = Iniciar\nde = Los\nreviewed = es, de\n"
	tab := engine.nlf_parse(src, "t.nlf")
	e := engine.nlf_find(tab, "a")
	testing.expect(t, e.reviewed["es"] && e.reviewed["de"])
	out := engine.nlf_write(tab)
	testing.expect(t, strings.contains(out, "reviewed = es, de"))
	tab2 := engine.nlf_parse(out, "t.nlf")
	testing.expect(t, engine.nlf_find(tab2, "a").reviewed["de"])
	engine.nlf_set(tab, "a", "es", "Empezar") // editing a cell clears only its own mark
	testing.expect(t, !e.reviewed["es"] && e.reviewed["de"])
	engine.nlf_set(tab, "a", "en", "Begin") // editing the source clears them all
	testing.expect(t, len(e.reviewed) == 0)
	testing.expect(t, !strings.contains(engine.nlf_write(tab), "reviewed"))
}

@(test)
shaping_runs_split_by_script :: proc(t: ^testing.T) {
	runs := engine.split_runs("Hello नमस्ते world")
	testing.expect_value(t, len(runs), 3)
	if len(runs) == 3 {
		testing.expect_value(t, runs[0], "Hello ")
		testing.expect_value(t, runs[1], "नमस्ते ")
		testing.expect_value(t, runs[2], "world")
	}
	testing.expect(t, engine.needs_shaping("สวัสดี"))
	testing.expect(t, !engine.needs_shaping("Hola ñandú مرحبا שלום"))
	testing.expect_value(t, len(engine.split_runs("plain")), 1)
}

@(test) text_patch_roundtrip :: proc(t: ^testing.T) {
	cases := [][2]string{
		{"a\nb\nc", "a\nB\nc"},
		{"a\nb\nc", "a\nc"},
		{"a\nc", "a\nb\nc"},
		{"a", ""},
		{"", "a\nb"},
		{"x\ny\n", "x\ny\nz\n"},
		{"same", "same"},
		{"1\n2\n3\n4\n5", "1\nX\n3\nY\n5"},
		{"a\n\nb", "a\nb"},
	}
	for c in cases {
		p := engine.text_patch_between(c[0], c[1])
		got, ok := engine.text_patch_apply(c[0], p)
		testing.expect(t, ok)
		testing.expect_value(t, got, c[1])
		back := engine.text_patch_between(c[1], c[0])
		got2, _ := engine.text_patch_apply(c[1], back)
		testing.expect_value(t, got2, c[0])
		engine.text_patch_destroy(p); engine.text_patch_destroy(back); delete(got); delete(got2)
	}
}

@(test) localized_assets_pick_the_language_version :: proc(t: ^testing.T) {
	sync.guard(&engine_g_lock)
	context.allocator = runtime.default_allocator() // the cache of localized_path outlives this test
	engine.vfs_mount_dir("examples/languages")
	engine.i18n_set_fallback("")
	check :: proc(t: ^testing.T, locale, want: string) {
		engine.i18n_set_locale(locale)
		testing.expect_value(t, engine.localized_path("flag.png"), want)
	}
	check(t, "es", "flag.es.png")
	check(t, "es-MX", "flag.es.png") // region falls back to the language
	check(t, "ja", "flag.ja.png")
	check(t, "ru", "flag.png")        // no version: the normal file
	check(t, "xx", "flag.png")        // pseudo-language never swaps files
	engine.i18n_set_fallback("ja")
	check(t, "ru", "flag.ja.png")     // project fallback language
	testing.expect_value(t, engine.localized_path("nofile.png"), "nofile.png")
}

@(test) project_reads_fonts_per_language :: proc(t: ^testing.T) {
	p := engine.parse_project("name = \"x\"\nfont_fallback = \"a.ttf\"\nfont.ja = \"jp.ttf\"\nfont_fallback.zh-TW = \"tc.ttf, b.ttf\"\n")
	testing.expect_value(t, p.font_lang["ja"], "jp.ttf")
	testing.expect_value(t, len(p.fallback_lang["zh-TW"]), 2)
	testing.expect_value(t, p.fallback_lang["zh-TW"][0], "tc.ttf")
	testing.expect_value(t, p.font_fallback[0], "a.ttf")
	sync.guard(&engine_g_lock)
	engine.g = new(engine.Engine)
	engine.g.project = p
	set_locale :: proc(code: string) { context.allocator = runtime.default_allocator(); engine.i18n_set_locale(code) }
	set_locale("zh-TW")
	list := engine.fallback_fonts()
	testing.expect_value(t, len(list), 3)
	testing.expect_value(t, list[0], "tc.ttf")
	testing.expect_value(t, list[2], "a.ttf")
	set_locale("ja")
	testing.expect_value(t, engine.language_font(""), "jp.ttf")
	testing.expect_value(t, engine.language_font("own.ttf"), "own.ttf")
	free(engine.g)
	engine.g = nil
}
