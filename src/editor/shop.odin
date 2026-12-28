package editor

import "core:fmt"
import "core:mem"
import "core:os"
import "core:strings"
import "core:unicode/utf8"
import mu "vendor:microui"
import "../engine"

// The window to export for Google Play: with which key the game is signed, and its password. If there is no key yet, one is made.
// `nuvia export android --aab` does the rest (play.odin, docs/EXPORT.md).
//
// The password is only here while this window is open, and then in the environment of the exporter, which is where it looks for it:
// it is never in a file, nor in the words of a command.

KEY_PASS :: "NUVIA_KEY_PASS" // src/command/key.odin

shop_key: string // the file of the last key that was used (prefs.odin)

@(private = "file", rodata)
KEY_ENDS := []string{".keystore", ".jks"}

@(private = "file")
Box :: struct { buf: [1024]u8, len: int }

@(private = "file")
Shop :: struct {
	open: bool,
	path: Box,
	pass: [2]Box, // and the same one again, when the key is going to be made
	want: ^Box,   // the one that is going to have the keyboard
	at:   int,    // the one that has it, or had it: 0 = path
	bad:  string, // what is wrong with what was written
}
@(private = "file")
shop: Shop

shop_open :: proc() {
	shop.open, shop.bad = true, ""
	set_buf(shop.path.buf[:], &shop.path.len, shop_key != "" ? shop_key : selftest_wanted() ? "my.keystore" : fmt.tprintf("%s/nuvia-keys/my.keystore", engine.home_dir()))
	shop.want = &shop.pass[0]
}

shop_is_open :: proc() -> bool { return shop.open }

shop_shut :: proc() {
	shop.open = false
	for &p in shop.pass { mem.zero_explicit(&p.buf, len(p.buf)); p.len = 0 }
}

// The file that is written. Without all its folders, it is of the project: there it does not go in the game either (engine/pack.odin).
@(private = "file")
key_path :: proc() -> string {
	path := engine.normalize_path(strings.trim_space(string(shop.path.buf[:shop.path.len])))
	return path == "" || os.is_absolute_path(path) ? path : engine.normalize_path(project_path(path))
}

// Tab goes from one box to the next one.
shop_tab :: proc() {
	all := [3]^Box{&shop.path, &shop.pass[0], &shop.pass[1]}
	count := os.is_file(key_path()) ? 2 : 3
	shop.want = all[(shop.at + (ed.shift_down ? count - 1 : 1)) % count]
}

// Exports, or says what is missing.
@(private = "file")
shop_done :: proc(path: string, there: bool) {
	pass, again := string(shop.pass[0].buf[:shop.pass[0].len]), string(shop.pass[1].buf[:shop.pass[1].len])
	shop.want = &shop.pass[0]
	switch {
	case path == "" || os.is_dir(path): shop.bad, shop.want = "Say in which file your key is, or where to make it", &shop.path
	case there && pass == "": shop.bad = "Write its password"
	case !there && utf8.rune_count(pass) < 6: shop.bad = "The password needs 6 letters or more"
	case !there && again == "" && shop.bad != "The two passwords are not the same": shop.bad, shop.want = "Write the same password again", &shop.pass[1]
	case !there && pass != again: shop.bad, shop.want = "The two passwords are not the same", &shop.pass[1]
	case:
		engine.set_text(&shop_key, path)
		save_prefs()
		export_platform("android", path, pass, !there)
		shop_shut()
	}
}

shop_dialog :: proc(ctx: ^mu.Context, w: i32, opened: bool) -> (cnt: ^mu.Container) {
	WIDTH :: 500
	path := key_path()
	there := os.is_file(path)
	say := there ? T("This key signs the game: whoever has it can publish new versions.") : T("There is no key there yet, and one will be made with this password. Keep a copy of both: without them there are no new versions of your game.")
	lines := wrap_text(&ed.ui, .Sans, say, WIDTH - 30)
	own := engine.g.project.package_name != ""
	name := own ? nil : wrap_text(&ed.ui, .Sans, T("The game has no name of its own for Android: write one, like com.studio.game, in the settings of the project (Export). Once it is published it cannot be changed."), WIDTH - 30)

	title := T("Export for Google Play")
	cnt = mu.get_container(ctx, title)
	if opened { cnt.rect = {(w - WIDTH) / 2, 130, WIDTH, 300}; cnt.open = true; mu.bring_to_front(ctx, cnt) }
	if mu.begin_window(ctx, title, cnt.rect, {.NO_RESIZE, .NO_SCROLL}) {
		text :: proc(ctx: ^mu.Context, lines: []string, color: [4]u8) {
			for line in lines {
				mu.layout_row(ctx, {-1}, 15)
				r := mu.layout_next(ctx)
				mu.draw_text(ctx, ctx.style.font, line, {r.x + 4, r.y - 2}, mu_col(color))
			}
		}
		if !own { text(ctx, name, C_WARN); mu.layout_row(ctx, {-1}, 4); mu.layout_next(ctx) }
		mu.layout_row(ctx, {-34, -1}, 28)
		if shop.want != nil && ctx.mouse_pressed_bits == {} { mu.set_focus(ctx, mu.get_id(ctx, uintptr(&shop.want.buf))); shop.want = nil } // not in the frame of the click: it would lose it at once
		res := tbox(ctx, shop.path.buf[:], &shop.path.len, T("The file of your key"), whole = false)
		if icon_button(ctx, IC_FOLDER_OPEN, T("Choose from a list..."), false, C_TEXT) { pick_disk("shop_key", T("The file of your key"), KEY_ENDS, parent_dir(path)) }
		text(ctx, lines, C_TEXT_DIM)
		mu.layout_row(ctx, {-1}, 28)
		res |= secret_box(ctx, shop.pass[0].buf[:], &shop.pass[0].len, T("Its password"))
		if !there { res |= secret_box(ctx, shop.pass[1].buf[:], &shop.pass[1].len, T("The same password again")) }
		if .CHANGE in res { shop.bad = "" }
		for b, i in ([3]^Box{&shop.path, &shop.pass[0], &shop.pass[1]}) { if ctx.focus_id == mu.get_id(ctx, uintptr(&b.buf)) { shop.at = i } }
		mu.layout_row(ctx, {-1}, 18)
		r := mu.layout_next(ctx)
		if shop.bad != "" { mu.draw_text(ctx, ctx.style.font, T(shop.bad), {r.x + 4, r.y - 2}, mu_col(C_WARN)) }
		answer := buttons(ctx, {"Export", "Cancel"})
		cnt.rect.h = ctx.last_rect.y + ctx.last_rect.h + 10 - cnt.rect.y // as much as there is to say
		mu.draw_box(ctx, cnt.rect, mu_col(C_ACCENT))
		if answer == 1 { cnt.open = false }
		if answer == 0 || .SUBMIT in res { shop_done(path, there) }
		mu.end_window(ctx)
	}
	if v, ok := pick_take("shop_key"); ok { set_buf(shop.path.buf[:], &shop.path.len, v); shop.want, shop.bad = &shop.pass[0], "" }
	if !cnt.open { shop_shut() }
	return
}
