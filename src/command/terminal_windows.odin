package command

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
