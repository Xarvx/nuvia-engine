#+build !windows
package command

@(private)
alone_on_its_terminal :: proc() -> bool { return false } // elsewhere no terminal is opened for a program

@(private)
terminal_hide :: proc() {}
