package kscript

import "core:fmt"
import "core:strings"

// Script debugger core: breakpoints and stepping. The interpreter calls debug_hook() before every statement while
// `Debug.active` (some breakpoint or a step is pending); the host decides how to wait (engine/debug.odin: files shared with
// the editor). kscript knows nothing about files or windows: the host gives `pause` and reads the snapshot.

Debug_Mode :: enum { Run, Step_In, Step_Over, Step_Out }

Debug :: struct {
	breaks:   map[string]map[int]bool, // script path -> 1-based lines
	at_script: ^Script,       // the one of the last statement, and
	at_lines: ^map[int]bool,  // its lines: looking for a path in each statement would make the game twice as slow
	mode:     Debug_Mode,
	depth:    int,        // call depth the step started at
	active:   bool,       // breakpoints exist or a step is pending: statements are checked
	in_pause: bool,
	pause:    proc(it: ^Interp, path: string, line: int), // blocks until the host resumes; calls debug_resume
}

debug_refresh :: proc(it: ^Interp) { it.dbg.active = it.dbg.pause != nil && (len(it.dbg.breaks) > 0 || it.dbg.mode != .Run) }

// They are its own from now on, paths included.
debug_set_breaks :: proc(it: ^Interp, breaks: map[string]map[int]bool) {
	for path, lines in it.dbg.breaks { delete(path); delete(lines) }
	delete(it.dbg.breaks)
	it.dbg.breaks = breaks
	it.dbg.at_script, it.dbg.at_lines = nil, nil
	debug_refresh(it)
}

// Called by the host's `pause` callback once the user chose what to do next.
debug_resume :: proc(it: ^Interp, mode: Debug_Mode) {
	it.dbg.mode = mode
	it.dbg.depth = it.depth
	debug_refresh(it)
}

stmt_line :: proc(s: Stmt) -> int {
	switch st in s {
	case ^Var_Decl:      return st.line
	case ^Assign:        return st.line
	case ^Expr_Stmt:     return st.line
	case ^If_Stmt:       return st.line
	case ^While_Stmt:    return st.line
	case ^For_Stmt:      return st.line
	case ^Return_Stmt:   return st.line
	case ^Break_Stmt:    return st.line
	case ^Continue_Stmt: return st.line
	case ^Pass_Stmt:     return st.line
	case ^Match_Stmt:    return st.line
	}
	return 0
}

debug_hook :: proc(it: ^Interp, s: Stmt) {
	d := &it.dbg
	if d.in_pause || d.pause == nil { return }
	f := cur_frame(it)
	if f == nil { return }
	line := stmt_line(s)
	if line <= 0 { return }
	f.line = line
	if f.script == nil { return }
	if d.at_script != f.script { d.at_script, d.at_lines = f.script, &d.breaks[f.script.path] }
	stop := d.at_lines != nil && line in d.at_lines
	switch d.mode {
	case .Run:
	case .Step_In:   stop = true
	case .Step_Over: stop ||= it.depth <= d.depth
	case .Step_Out:  stop ||= it.depth < d.depth
	}
	if !stop { return }
	d.in_pause = true
	d.mode = .Run // the host sets the next mode with debug_resume
	d.pause(it, f.script.path, line)
	d.in_pause = false
}

short_value :: proc(v: Value) -> string {
	s := to_string(v)
	if len(s) > 120 {
		cut := 117
		for cut > 0 && s[cut] & 0xC0 == 0x80 { cut -= 1 } // not half a letter
		s = strings.concatenate({s[:cut], "..."}, context.temp_allocator)
	}
	s, _ = strings.replace_all(s, "\t", " ", context.temp_allocator)
	s, _ = strings.replace_all(s, "\n", " ", context.temp_allocator)
	return s
}

// What the debugger shows while paused, one record per line, tab separated:
//   F  function  path  line            call stack, innermost first
//   L  name  type  value               variables of the innermost function
//   S  name  type  value               variables of the script (self)
debug_snapshot :: proc(it: ^Interp) -> string {
	sb := strings.builder_make(context.temp_allocator)
	#reverse for f in it.frames { fmt.sbprintf(&sb, "F\t%s\t%s\t%d\n", f.fn != nil ? f.fn.name : "?", f.script != nil ? f.script.path : "", f.line) }
	f := cur_frame(it)
	if f == nil { return strings.to_string(sb) }
	if f.fn != nil {
		for l, i in f.fn.locals {
			if i >= len(f.fn.params) && (f.line <= l.from || f.line > l.to) { continue } // not there yet, or no longer
			v := it.stack[f.base + l.index]
			fmt.sbprintf(&sb, "L\t%s\t%s\t%s\n", l.name, l.type_name != "" ? l.type_name : type_name_of(v), short_value(v))
		}
	}
	if f.self != nil { for v, i in f.self.fields { fmt.sbprintf(&sb, "S\t%s\t%s\t%s\n", f.self.script.fields[i].name, type_name_of(v), short_value(v)) } }
	return strings.to_string(sb)
}
