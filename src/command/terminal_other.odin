#+build !windows
package command

import "core:fmt"
import "core:os"
import "core:strings"
import "core:sys/posix"

@(private)
alone_on_its_terminal :: proc() -> bool { return false } // elsewhere no terminal is opened for a program

@(private)
terminal_hide :: proc() {}

// Asks for something that must not be seen: a password. False = there is nobody at the other side.
@(private)
terminal_secret :: proc(ask: string) -> (text: string, ok: bool) {
	mode: posix.termios
	if posix.tcgetattr(posix.STDIN_FILENO, &mode) != .OK { return }
	fmt.eprint(ask)
	quiet := mode
	quiet.c_lflag -= {.ECHO}
	posix.tcsetattr(posix.STDIN_FILENO, .TCSAFLUSH, &quiet)
	defer posix.tcsetattr(posix.STDIN_FILENO, .TCSAFLUSH, &mode)
	line := make([]byte, 1024, context.temp_allocator)
	n, err := os.read(os.stdin, line)
	fmt.eprintln()
	if err != nil { return }
	text = strings.trim_right(string(line[:n]), "\r\n")
	return text, text != ""
}
