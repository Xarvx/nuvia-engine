# Debugger

Stop a game on a line of a script, look at where it is and what its variables hold, and go on step by step.

## Using it

1. Open a script and click the **gutter** (the numbers on the left) or press **F9**: a red dot marks the **breakpoint**.
2. Press **Play**. When the game reaches that line it stops: the script opens at the line (highlighted) and the console shows the **Debug** tab.
3. The Debug tab has the **call stack** (click a frame to open its line), the **locals** of the current function and the **variables of the script** (`self`).
4. Resume with the buttons or the keys:

| Action | Button | Key |
|---|---|---|
| Continue | Continue | F8 |
| Step over (next statement, calls run whole) | Step over | F10 |
| Step into (enter the called function) | Step into | F11 |
| Step out (until the function returns) | Step out | Shift+F11 |

Breakpoints are kept per project in `.nuvia/dbg_breaks` (`path<TAB>line`) and you can add or remove them while the game runs.

## Limits

- Only in **debug** runs started from the editor (the Konsole's *Debug* mode). Release exports never contain the debugger channel.
- While stopped, the game window does not redraw (the game is paused on purpose).
- Steps go statement by statement. Values are shown as text, cut at 120 characters.

## How it works

`kscript/debug.odin` checks a statement before running it (only while a breakpoint or a step is pending) and asks the host to pause.
`engine/debug.odin` is the host: it reads `.nuvia/dbg_breaks`, and when stopped writes `.nuvia/dbg_state` (`P` position, `F` stack,
`L` locals, `S` script variables) and waits for `.nuvia/dbg_cmd` (`continue`, `in`, `over`, `out`). The editor side is `editor/debugger.odin`.
