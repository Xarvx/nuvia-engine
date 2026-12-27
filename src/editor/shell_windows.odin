package editor

import "core:fmt"
import "core:os"
import "core:strings"
import win32 "core:sys/windows"

// What is asked of Windows: to open a file with its program, to show it in its folder, to throw it away.

HAS_BIN :: true // what is thrown away can be taken back

@(private = "file")
windows_path :: proc(rel: string) -> string {
	full, err := os.get_absolute_path(project_path(rel), context.temp_allocator)
	if err != nil { full = project_path(rel) }
	out, _ := strings.replace_all(full, "/", "\\", context.temp_allocator)
	return out
}

@(private = "file")
ask_shell :: proc(what, with: string) -> bool {
	params := with != "" ? win32.utf8_to_wstring(with, context.temp_allocator) : nil
	return uintptr(win32.ShellExecuteW(nil, win32.L("open"), win32.utf8_to_wstring(what, context.temp_allocator), params, nil, win32.SW_SHOWNORMAL)) > 32
}

open_external :: proc(rel: string) { if !ask_shell(windows_path(rel), "") { set_status("cannot open %s", rel) } }

show_in_system :: proc(rel: string) { if !ask_shell("explorer.exe", fmt.tprintf("/select,\"%s\"", windows_path(rel))) { set_status("cannot open %s", rel) } }

throw_away :: proc(rel: string) -> bool {
	from := make([]u16, len(windows_path(rel)) + 2, context.temp_allocator) // a list of names, which ends in an empty one
	if n := win32.utf8_to_utf16_buf(from[:len(from) - 1], windows_path(rel)); len(n) == 0 { return false }
	what := win32.SHFILEOPSTRUCTW{
		wFunc = win32.FO_DELETE,
		pFrom = cstring16(raw_data(from)),
		fFlags = win32.FOF_ALLOWUNDO | win32.FOF_NOCONFIRMATION | win32.FOF_SILENT | win32.FOF_NOERRORUI,
	}
	return win32.SHFileOperationW(&what) == 0 && !what.fAnyOperationsAborted && !os.exists(project_path(rel))
}
