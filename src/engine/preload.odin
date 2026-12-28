package engine

import "core:fmt"
import "core:strings"
import ks "../kscript"

// Game.preload: what will be needed later is read now. A file is read the first time that something appears or is heard, and in the
// middle of the game that can be seen as a jerk.

// `path`: a file, or a folder with all that there is inside. A scene comes with what is in it: its scripts, its pictures, its sounds and
// the scenes it is made of. "" = it is ready; or else, what is wrong.
preload :: proc(path: string) -> (problem: string) {
	seen := make(map[string]bool, context.temp_allocator)
	p := normalize_path(path)
	if is_game_file(p) { return file_ready(p, &seen) }
	inside := vfs_below(p)
	if len(inside) == 0 { return fmt.tprintf("there is no file nor folder called \"%s\"", path) }
	for f in inside { file_ready(f, &seen) } // one that cannot be read says it when it is used
	return ""
}

@(private = "file")
file_ready :: proc(path: string, seen: ^map[string]bool) -> (problem: string) {
	if seen[path] { return "" }
	seen[path] = true
	ready: bool
	switch strings.to_lower(path[max(strings.last_index_byte(path, '.'), 0):], context.temp_allocator) {
	case ".nscn":
		f := scene_file(path)
		if f.error != "" { return f.error }
		for l in f.lines {
			if l.is_node { if l.scene != "" { file_ready(normalize_path(l.scene), seen) }; continue }
			tokens, _, _ := ks.tokenize(l.text, context.temp_allocator)
			for t in tokens { // a scene that is only named is another place to go to, and not a part of this one
				if t.kind == .String && is_game_file(t.text) && !strings.has_suffix(t.text, ".nscn") { file_ready(normalize_path(t.text), seen) }
			}
		}
		return ""
	case ".ks":
		_, problem = read_script(path)
		return
	case ".png", ".jpg", ".jpeg", ".bmp": ready = !load_texture(path).missing
	case ".wav", ".ogg":                  ready = load_sound(path).frames > 0
	case ".ttf", ".otf":                  ready = font_file(path) != nil
	case ".glb", ".gltf", ".obj":         ready = load_model(path) != nil
	case: return ""
	}
	return ready ? "" : fmt.tprintf("%s %s", path, vfs_exists(path) ? "cannot be read" : "is not there")
}
