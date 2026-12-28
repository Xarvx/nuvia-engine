package editor

import "core:hash"
import "../engine"

// What can be undone. What can be written as a text (the open scene, the open table of texts) has its text of now here, with the
// small changes that take it back one by one, and those that take it forth again.

Step :: struct { patch: engine.Text_Patch, at: int }

History :: struct {
	now:         string,
	mark, saved: u64, // of the text of now, and of the one on disk
	back, forth: [dynamic]Step,
	size:        int, // of the changes, in bytes
}

@(private = "file")
STEPS_MAX :: 500
@(private = "file")
SIZE_MAX :: 64 << 20

@(private = "file")
steps_done: int // in all of them, to know which was the last one

// Another text begins, the one on disk: there is nothing to undo.
history_start :: proc(h: ^History, text: string) {
	forget(h, &h.back)
	forget(h, &h.forth)
	engine.set_text(&h.now, text)
	h.mark = mark_of(text)
	h.saved = h.mark
}

history_saved :: proc(h: ^History) { h.saved = h.mark }

// Is it not as it is on disk? Undoing what was changed leaves nothing to save.
history_dirty :: proc(h: ^History) -> bool { return h.mark != h.saved }

// The text is now another one. false = it is the same.
history_step :: proc(h: ^History, text: string) -> bool {
	if text == h.now { return false }
	forget(h, &h.forth)
	add(h, &h.back, engine.text_patch_between(text, h.now))
	engine.set_text(&h.now, text)
	h.mark = mark_of(text)
	for len(h.back) > 1 && (len(h.back) > STEPS_MAX || h.size > SIZE_MAX) {
		drop(h, h.back[0])
		ordered_remove(&h.back, 0)
	}
	return true
}

// One step back, or forth. `put` makes what there is again from its text; when it cannot, nothing changes.
history_go :: proc(h: ^History, forth: bool, put: proc(text: string) -> bool) -> bool {
	from, to := forth ? &h.forth : &h.back, forth ? &h.back : &h.forth
	if len(from) == 0 { return false }
	step := from[len(from) - 1]
	text, fits := engine.text_patch_apply(h.now, step.patch)
	if !fits { set_status("undo failed: the history does not fit"); return false }
	defer delete(text)
	if !put(text) { return false }
	pop(from)
	drop(h, step)
	add(h, to, engine.text_patch_between(text, h.now))
	engine.set_text(&h.now, text)
	h.mark = mark_of(text)
	return true
}

// Of two histories, the one where this is greater is the one that was used last. 0 = there is nowhere to go.
history_last :: proc(h: ^History, forth: bool) -> int {
	list := forth ? h.forth[:] : h.back[:]
	return len(list) == 0 ? 0 : list[len(list) - 1].at
}

@(private = "file")
mark_of :: proc(text: string) -> u64 { return hash.fnv64a(transmute([]byte)text) }

@(private = "file")
add :: proc(h: ^History, list: ^[dynamic]Step, patch: engine.Text_Patch) {
	steps_done += 1
	h.size += len(patch.middle)
	append(list, Step{patch, steps_done})
}

@(private = "file")
drop :: proc(h: ^History, step: Step) {
	h.size -= len(step.patch.middle)
	engine.text_patch_destroy(step.patch)
}

@(private = "file")
forget :: proc(h: ^History, list: ^[dynamic]Step) {
	for step in list { drop(h, step) }
	clear(list)
}

// ---------------- undo and redo ----------------

// They are for what is in front. Beside the table of texts there are also the tree and the inspector: there, for what was used last.
@(private = "file")
in_front :: proc(forth: bool) -> ^History {
	return ed.tab == .Text && history_last(&tr.history, forth) > history_last(&ed.history, forth) ? &tr.history : &ed.history
}

undo_step :: proc(forth: bool) {
	commit_if_idle_now()
	h := in_front(forth)
	if !history_go(h, forth, h == &ed.history ? restore_scene : texts_put) { return }
	if h == &ed.history { ed.dirty = history_dirty(h) } else { texts_show() }
	log_event(.Info, forth ? "Redo" : "Undo")
}

do_undo :: proc() { undo_step(false) }
do_redo :: proc() { undo_step(true) }

can_undo :: proc() -> bool { return len(in_front(false).back) > 0 || ed.changed }
can_redo :: proc() -> bool { return len(in_front(true).forth) > 0 }
