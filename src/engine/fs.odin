package engine

import "core:mem/virtual"
import "core:os"
import "core:strings"
import "core:time"

// Thin wrappers so the rest of the engine does not depend on core:os signature changes.
read_file :: proc(path: string, allocator := context.allocator) -> ([]byte, bool) {
	data, err := os.read_entire_file(path, allocator)
	if err != nil { delete(data, allocator); return nil, false }
	return data, true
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
	if !o.failed && os.rename(o.aside, o.path) != nil {
		// something has the old one open (an antivirus, another program): write over it, now that it is known to fit
		data, ok := read_file(o.aside)
		o.failed = !ok || !write_file(o.path, data)
		delete(data)
		os.remove(o.aside)
	} else if o.failed { os.remove(o.aside) }
	return !o.failed
}

remove_file :: proc(path: string) -> bool { return os.remove(path) == nil }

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
