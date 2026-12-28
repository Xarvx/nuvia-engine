package command

import "core:fmt"
import "core:strings"
import win32 "core:sys/windows"

foreign import kernel32 "system:Kernel32.lib"

@(default_calling_convention = "system")
foreign kernel32 {
	GetConsoleProcessList :: proc(list: [^]win32.DWORD, count: win32.DWORD) -> win32.DWORD ---
}

// Windows opens a terminal for a program that is started from its folder or from a shortcut: nobody else is in it.
@(private)
alone_on_its_terminal :: proc() -> bool {
	list: [2]win32.DWORD
	return GetConsoleProcessList(raw_data(list[:]), len(list)) == 1
}

// The editor does not need that terminal. It is hidden and not closed: the games that are started from here would open
// another one.
@(private)
terminal_hide :: proc() { if alone_on_its_terminal() { win32.ShowWindow(win32.GetConsoleWindow(), win32.SW_HIDE) } }

// Asks for something that must not be seen: a password. False = there is nobody at the other side.
@(private)
terminal_secret :: proc(ask: string) -> (text: string, ok: bool) {
	keys := win32.GetStdHandle(win32.STD_INPUT_HANDLE)
	mode: win32.DWORD
	if !win32.GetConsoleMode(keys, &mode) { return }
	fmt.eprint(ask)
	win32.SetConsoleMode(keys, (mode | win32.ENABLE_LINE_INPUT | win32.ENABLE_PROCESSED_INPUT) &~ win32.ENABLE_ECHO_INPUT)
	defer win32.SetConsoleMode(keys, mode)
	line: [512]u16
	n: win32.DWORD
	read := win32.ReadConsoleW(keys, &line, len(line), &n, nil)
	fmt.eprintln()
	if !read { return }
	text, _ = win32.utf16_to_utf8(line[:n])
	text = strings.trim_right(text, "\r\n")
	return text, text != ""
}
