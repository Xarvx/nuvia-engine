package editor

import "core:strings"
import SDL "vendor:sdl2"
import "../engine"

// What other programs change while a project is open: a picture that is painted again, a script that is written somewhere else,
// a scene that is inside this one. Nothing that was written here is lost without saying it.

disk_watch :: proc() { // every frame
	@(static) next: u64
	now := sdl_ticks()
	if now < next || writing != 0 || ed.drag != .None || mouse_state(nil, nil) & u32(SDL.BUTTON_LMASK) != 0 { return }
	next = now + 1000
	project_look()
	scripts_look()
	scenes_look()
	texts_look()
}

// The window is in front again: whoever was in another program comes back from there.
disk_back :: proc() {
	scan_files()
	engine.textures_refresh()
	if engine.models_refresh() && scene_root() != nil {
		commit_if_idle_now()
		restore_scene(ed.history.now)
	}
}

scripts_look :: proc() {
	@(static) written: map[string]i64
	for path in engine.g.interp.scripts { // to know the variables they have now
		t := engine.file_mtime(project_path(path))
		if old, known := written[path]; !known { written[strings.clone(path)] = t } else if t != old {
			written[path] = t
			_, _ = engine.read_script(path)
		}
	}
	for d in ed.docs {
		t := engine.file_mtime(project_path(d.path))
		if t == 0 || t == d.stamp { continue }
		d.stamp = t
		data, ok := engine.read_file(project_path(d.path), context.temp_allocator)
		if !ok || same_text(string(data), doc_text(d)) { continue }
		if d.dirty { set_status("%s has also changed outside: saving it here would undo that", d.path); continue }
		doc_set_again(d, string(data))
		set_status("%s has changed outside: this is how it is now", d.path)
	}
}

@(private = "file")
same_text :: proc(a, b: string) -> bool {
	x, _ := strings.remove_all(a, "\r", context.temp_allocator)
	return strings.trim_right(x, "\n") == strings.trim_right(b, "\n")
}

// The text of an open script is another one, and that is how it is on disk. It can be undone, and the cursor stays where it was.
doc_set_again :: proc(d: ^Doc, text: string) {
	if same_text(text, doc_text(d)) { d.dirty = false; return }
	x, y, top := d.cx, d.cy, d.top
	before_edit(d, true)
	doc_set_text(d, text)
	d.cy = clamp(y, 0, len(d.lines) - 1)
	d.cx = clamp(x, 0, len(d.lines[d.cy]))
	d.ax, d.ay, d.top = d.cx, d.cy, top
	d.dirty, d.checked = false, false
	d.stamp = engine.file_mtime(project_path(d.path))
}

scenes_look :: proc() {
	if scene_root() == nil || !engine.scenes_changed() { return }
	mine := engine.scene_is_old(ed.scene_path)
	commit_if_idle_now()
	engine.scenes_refresh()
	if !mine { restore_scene(ed.history.now); return } // what is changed here stays; the rest is as those scenes say now
	data, ok := engine.vfs_read_temp(ed.scene_path)
	if !ok { set_status("%s is no longer there: saving makes it again", ed.scene_path); ed.dirty = true; return }
	if ed.dirty { set_status("%s has also changed outside: saving it here would undo that", ed.scene_path); return }
	scene, err := engine.parse_scene(string(data), ed.scene_path)
	if err != "" { set_status("%s", err); return }
	text := engine.scene_to_string(scene)
	defer delete(text)
	engine.node_destroy(scene)
	if !history_step(&ed.history, text) { return }
	restore_scene(ed.history.now)
	scene_is_saved()
	set_status("%s has changed outside: this is how it is now", ed.scene_path)
}
