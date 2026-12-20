package engine

import "core:strings"

// Small line patches, used by the editor's undo/redo: instead of keeping every serialised scene, each step keeps only the
// lines that changed. A patch turns one text into another by replacing a single block of lines (the lines between the
// common start and the common end of both texts), which is what one edit of a scene file looks like.

Text_Patch :: struct {
	prefix: int,    // lines kept at the start
	suffix: int,    // lines kept at the end
	lines:  int,    // how many lines `middle` holds (0 = the block is removed)
	middle: string, // the lines that go between, joined with \n
}

// The patch that, applied to `from`, gives `to`.
text_patch_between :: proc(from, to: string) -> Text_Patch {
	a := strings.split(from, "\n", context.temp_allocator)
	b := strings.split(to, "\n", context.temp_allocator)
	n := min(len(a), len(b))
	p := 0
	for p < n && a[p] == b[p] { p += 1 }
	s := 0
	for s < n - p && a[len(a) - 1 - s] == b[len(b) - 1 - s] { s += 1 }
	mid := b[p:len(b) - s]
	return {prefix = p, suffix = s, lines = len(mid), middle = strings.join(mid, "\n")}
}

// Applies it to `text` (the one it was made from). The result is a new string; ok is false if the patch does not fit.
text_patch_apply :: proc(text: string, p: Text_Patch) -> (out: string, ok: bool) {
	a := strings.split(text, "\n", context.temp_allocator)
	if p.prefix + p.suffix > len(a) { return "", false }
	parts := make([dynamic]string, context.temp_allocator)
	append(&parts, ..a[:p.prefix])
	if p.lines > 0 { append(&parts, ..strings.split(p.middle, "\n", context.temp_allocator)) }
	append(&parts, ..a[len(a) - p.suffix:])
	return strings.join(parts[:], "\n"), true
}

text_patch_destroy :: proc(p: Text_Patch) { delete(p.middle) }
