package main

import "core:os"
import "command"
import "engine"

// The program: a game, when it has one inside (or beside it); when it does not, Nuvia, which does what it is asked for.
main :: proc() {
	program, err := os.get_executable_path(context.allocator)
	if err != nil { program = os.args[0] }

	if is_game, problem := engine.mount_game(program); is_game {
		if problem != "" { engine.cannot_start("%s", problem) }
		os.exit(problem == "" && engine.play() ? 0 : 1)
	}
	os.exit(command.obey(os.args[1:], program))
}
