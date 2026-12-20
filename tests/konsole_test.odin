package tests

import "core:strings"
import "core:testing"
import "../src/engine"

@(test)
konsole_is_off_in_packed_builds_unless_the_export_says_otherwise :: proc(t: ^testing.T) {
	// a packed build: only the value the exporter wrote counts
	testing.expect_value(t, engine.konsole_decide(true, ""), engine.Konsole_Mode.Off)
	testing.expect_value(t, engine.konsole_decide(true, "off"), engine.Konsole_Mode.Off)
	testing.expect_value(t, engine.konsole_decide(true, "garbage"), engine.Konsole_Mode.Off)
	testing.expect_value(t, engine.konsole_decide(true, "ON"), engine.Konsole_Mode.Off) // exact values only
	testing.expect_value(t, engine.konsole_decide(true, "on"), engine.Konsole_Mode.Limited)
	testing.expect_value(t, engine.konsole_decide(true, "debug"), engine.Konsole_Mode.Debug)
	// development runs
	testing.expect_value(t, engine.konsole_decide(false, ""), engine.Konsole_Mode.Debug)
	testing.expect_value(t, engine.konsole_decide(false, "off"), engine.Konsole_Mode.Off)
}

@(test)
export_overwrites_the_konsole_line :: proc(t: ^testing.T) {
	src := "name = \"x\"\nkonsole = debug\nkonsole =on\nwidth = 640\n"
	out := engine.project_text_with_konsole(src, "off")
	testing.expect_value(t, strings.count(out, "konsole"), 1)
	testing.expect(t, strings.has_suffix(out, "konsole = off\n"))
	p := engine.parse_project(out)
	testing.expect_value(t, p.konsole, "off")
	testing.expect_value(t, p.width, 640)
	// a user trying to keep the debug flag in a release export loses it
	testing.expect_value(t, engine.konsole_decide(true, engine.parse_project(engine.project_text_with_konsole("konsole = debug\n", "off")).konsole), engine.Konsole_Mode.Off)
}

@(test)
konsole_password_hash :: proc(t: ^testing.T) {
	a := engine.konsole_hash("secret")
	testing.expect_value(t, len(a), 64)
	testing.expect_value(t, a, engine.konsole_hash("secret"))
	testing.expect(t, a != engine.konsole_hash("Secret"))
	testing.expect(t, !strings.contains(a, "secret"))
}
