package tests

import "core:testing"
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
	testing.expect(t, engine.valid_global_name("Score_2"))
	testing.expect(t, !engine.valid_global_name("2x"))
	testing.expect(t, engine.reserved_global("Input") && engine.reserved_global("Sprite2D") && !engine.reserved_global("Score"))
}
