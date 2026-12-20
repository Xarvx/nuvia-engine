package engine

import "core:os"
import "core:time"

// Thin wrappers so the rest of the engine does not depend on core:os signature changes.
read_file :: proc(path: string, allocator := context.allocator) -> ([]byte, bool) {
	data, err := os.read_entire_file(path, allocator)
	return data, err == nil
}

write_file :: proc(path: string, data: []byte) -> bool {
	return os.write_entire_file(path, data) == nil
}

remove_file :: proc(path: string) -> bool { return os.remove(path) == nil }

// Last modification time in nanoseconds since 1970 (0 when the file is missing).
file_mtime :: proc(path: string) -> i64 {
	fi, err := os.stat(path, context.temp_allocator)
	if err != nil { return 0 }
	return time.to_unix_nanoseconds(fi.modification_time)
}
