package editor

import "core:fmt"
import "core:os"
import "core:strings"
import win32 "core:sys/windows"

// What is asked of Windows: to open a file with its program, to show it in its folder, to throw it away.

HAS_BIN :: true // what is thrown away can be taken back

@(private = "file")
windows_path :: proc(path: string) -> string {
	full, err := os.get_absolute_path(path, context.temp_allocator)
	out, _ := strings.replace_all(err == nil ? full : path, "/", "\\", context.temp_allocator)
	return out
}

@(private = "file")
ask_shell :: proc(what, with: string) -> bool {
	params := with != "" ? win32.utf8_to_wstring(with, context.temp_allocator) : nil
	return uintptr(win32.ShellExecuteW(nil, win32.L("open"), win32.utf8_to_wstring(what, context.temp_allocator), params, nil, win32.SW_SHOWNORMAL)) > 32
}

open_external :: proc(rel: string) { if !ask_shell(windows_path(project_path(rel)), "") { set_status("cannot open %s", rel) } }

show_in_system :: proc(rel: string) { if !ask_shell("explorer.exe", fmt.tprintf("/select,\"%s\"", windows_path(project_path(rel)))) { set_status("cannot open %s", rel) } }

// A file or a folder, with all it has.
throw_away :: proc(path: string) -> bool {
	name := windows_path(path)
	from := make([]u16, len(name) + 2, context.temp_allocator) // a list of names, which ends in an empty one
	if n := win32.utf8_to_utf16_buf(from[:len(from) - 1], name); len(n) == 0 { return false }
	what := win32.SHFILEOPSTRUCTW{
		wFunc = win32.FO_DELETE,
		pFrom = cstring16(raw_data(from)),
		fFlags = win32.FOF_ALLOWUNDO | win32.FOF_NOCONFIRMATION | win32.FOF_SILENT | win32.FOF_NOERRORUI,
	}
	return win32.SHFileOperationW(&what) == 0 && !what.fAnyOperationsAborted && !os.exists(path)
}
