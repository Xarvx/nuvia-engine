package engine

import "core:os"

// Thin wrappers so the rest of the engine does not depend on core:os signature changes.
read_file :: proc(path: string, allocator := context.allocator) -> ([]byte, bool) {
	data, err := os.read_entire_file(path, allocator)
	return data, err == nil
}

write_file :: proc(path: string, data: []byte) -> bool {
	return os.write_entire_file(path, data) == nil
}
