package engine

import "core:mem/virtual"
import "core:os"
import "core:strings"
import "core:time"
import "core:unicode/utf8"
import "../uni"

// Thin wrappers so the rest of the engine does not depend on core:os signature changes.
read_file :: proc(path: string, allocator := context.allocator) -> ([]byte, bool) {
	data, err := os.read_entire_file(path, allocator)
	if err != nil { delete(data, allocator); return nil, false }
	return data, true
}

// A file of text, in UTF-8 whatever program wrote it.
read_text :: proc(path: string) -> (string, bool) {
	data, ok := read_file(path, context.temp_allocator)
	return uni.text_of(data), ok
}

write_file :: proc(path: string, data: []byte) -> bool {
	return os.write_entire_file(path, data) == nil
}

// Like write_file, for what cannot be lost: the old file stays whole until the new one is complete, so neither a power
// cut nor a full disk leaves half of it.
write_file_whole :: proc(path: string, data: []byte) -> bool {
	o := file_out_open(path)
	file_out_write(&o, data)
	return file_out_close(&o)
}

// A file written in pieces: it goes to `<path>.new` and takes its place when it is complete.
File_Out :: struct {
	path, aside: string,
	f:           ^os.File,
	failed:      bool,
}

file_out_open :: proc(path: string) -> (o: File_Out) {
	o.path = path
	o.aside = strings.concatenate({path, ".new"}, context.temp_allocator)
	err: os.Error
	o.f, err = os.open(o.aside, {.Write, .Create, .Trunc})
	o.failed = err != nil
	return
}

file_out_write :: proc(o: ^File_Out, data: []byte) {
	if o.failed || len(data) == 0 { return }
	n, err := os.write(o.f, data)
	if err != nil || n != len(data) { o.failed = true }
}

file_out_close :: proc(o: ^File_Out) -> bool {
	if o.f != nil {
		if os.close(o.f) != nil { o.failed = true }
		o.f = nil
	}
	if !o.failed && !move_file(o.aside, o.path) {
		// another program has the old one open: write over it, now that it is known to fit
		data, ok := read_file(o.aside)
		o.failed = !ok || !write_file(o.path, data)
		delete(data)
		os.remove(o.aside)
	} else if o.failed { os.remove(o.aside) }
	return !o.failed
}

// A copy of a file, that is there when all of it is.
copy_file_whole :: proc(from, to: string) -> bool {
	aside := strings.concatenate({to, ".new"}, context.temp_allocator)
	if os.copy_file(aside, from) == nil && move_file(aside, to) { return true }
	os.remove(aside)
	return false
}

// A file or a folder. If there is a file at `to`, this one takes its place.
move_file :: proc(from, to: string) -> bool { return soon(os.rename, from, to) }

remove_file :: proc(path: string) -> bool { return soon(proc(path, _: string) -> os.Error { return os.remove(path) }, path, "") }

// On Windows a file cannot be moved nor removed while somebody reads it: an antivirus, or the editor what a game says. A moment later, it can.
@(private = "file")
soon :: proc(what: proc(a, b: string) -> os.Error, a, b: string) -> bool {
	for wait in ([]time.Duration{0, 1, 2, 4, 8, 16}) {
		if wait > 0 { time.sleep(wait * time.Millisecond) }
		err := what(a, b)
		if err == nil || err == .Not_Exist { return err == nil }
	}
	return false
}

// A whole file as memory that the system reads when it is used: a big game does not have to fit in memory to start.
// It is read only, and lasts until the program ends.
map_file :: proc(path: string) -> ([]byte, bool) {
	data, err := virtual.map_file_from_path(path, {.Read})
	if err == nil && raw_data(data) != nil && len(data) > 0 { return data, true }
	return read_file(path)
}

unmap_file :: proc(data: []byte) { virtual.unmap_file(data) }

// Last modification time in nanoseconds since 1970 (0 when the file is missing).
file_mtime :: proc(path: string) -> i64 {
	fi, err := os.stat(path, context.temp_allocator)
	if err != nil { return 0 }
	return time.to_unix_nanoseconds(fi.modification_time)
}

// The folder of the person who uses this computer.
home_dir :: proc() -> string {
	h := os.get_env("USERPROFILE", context.temp_allocator)
	if h == "" { h = os.get_env("HOME", context.temp_allocator) }
	return normalize_path(h)
}

// A name as a file can be called in every system: "AC/DC: live?" -> "AC DC live". (In the temp allocator.)
file_name_of :: proc(name: string, without := "game") -> string {
	sb := strings.builder_make(context.temp_allocator)
	space := false
	for r in name {
		if r <= ' ' || r == 127 || r == utf8.RUNE_ERROR || strings.contains_rune(`<>:"/\|?*`, r) { space = true; continue }
		if len(sb.buf) + 5 > 80 { break } // a folder and an extension go with it
		if space && len(sb.buf) > 0 { strings.write_byte(&sb, ' ') }
		space = false
		strings.write_rune(&sb, r)
	}
	s := strings.trim_left(strings.trim_right(strings.to_string(sb), ". "), ".- ") // hidden in Linux, or like an option
	if s == "" { return without }
	first := strings.to_upper(s[:strings.index_byte(s, '.') if strings.index_byte(s, '.') >= 0 else len(s)], context.temp_allocator)
	for r in ([]string{"CON", "PRN", "AUX", "NUL"}) { if first == r { return strings.concatenate({"_", s}, context.temp_allocator) } } // things of Windows
	if len(first) == 4 && (first[:3] == "COM" || first[:3] == "LPT") && first[3] >= '0' && first[3] <= '9' { return strings.concatenate({"_", s}, context.temp_allocator) }
	return s
}
