package tests

import "core:strings"
import "core:testing"
import "../src/uni"

@(test)
csv_quotes_and_breaks :: proc(t: ^testing.T) {
	rows := uni.csv_parse("a,\"b,c\",\"d \"\"q\"\"\"\r\n1,\"x\ny\",3\r\n", ',')
	testing.expect_value(t, len(rows), 2)
	testing.expect_value(t, rows[0][1], "b,c")
	testing.expect_value(t, rows[0][2], "d \"q\"")
	testing.expect_value(t, rows[1][1], "x\ny")
}

@(test)
csv_bom_and_semicolon :: proc(t: ^testing.T) {
	src := "\xEF\xBB\xBFkey;es\nhi;hola\n"
	testing.expect_value(t, uni.csv_detect_sep(src), u8(';'))
	rows := uni.csv_parse(src, ';')
	testing.expect_value(t, rows[0][0], "key")
	testing.expect_value(t, rows[1][1], "hola")
}

@(test)
csv_round_trip :: proc(t: ^testing.T) {
	sb := strings.builder_make(context.temp_allocator)
	uni.csv_row(&sb, {"k", "line1\nline2", "say \"hi\", ok", "日本語"}, ',')
	rows := uni.csv_parse(strings.to_string(sb), ',')
	testing.expect_value(t, len(rows), 1)
	testing.expect_value(t, rows[0][1], "line1\nline2")
	testing.expect_value(t, rows[0][2], "say \"hi\", ok")
	testing.expect_value(t, rows[0][3], "日本語")
}

@(test)
tsv_from_excel :: proc(t: ^testing.T) {
	rows := uni.csv_parse("a\tb\nc\t\n", '\t')
	testing.expect_value(t, len(rows), 2)
	testing.expect_value(t, len(rows[1]), 2)
	testing.expect_value(t, rows[1][1], "")
}

@(test)
pseudo_keeps_placeholders :: proc(t: ^testing.T) {
	p := uni.pseudo("Hi {name}!")
	testing.expect(t, strings.contains(p, "{name}"))
	testing.expect(t, strings.has_prefix(p, "[!") && strings.has_suffix(p, "!]"))
	testing.expect(t, len(p) > len("Hi {name}!"))
}
