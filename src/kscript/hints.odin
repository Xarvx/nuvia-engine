package kscript

// What to write here instead of what is written in other languages and engines. It is told with the error, and it is all there is:
// none of these words does anything.

// What somebody who comes from another language may write where it means nothing, and how it is said here. "" = nothing is known of it.
@(private)
word_hint :: proc(word: string) -> string {
	switch word {
	case "let", "local", "auto", "dim", "int", "float", "bool", "str", "string", "String", "double", "char", "val", "mut": return "variables are written: var name = value"
	case "def", "function", "fn", "fun", "sub", "void", "proc", "public", "private", "protected", "static", "override", "virtual": return "functions are written: func name(a, b):"
	case "elseif", "elsif", "elif": return "write elif, in line with its if"
	case "switch", "case", "default", "when", "select": return "to choose between several values, write match x: and inside, in a line for each, 1: or 2, 3: or _: for the rest"
	case "foreach", "repeat", "loop", "until", "do", "forever": return "loops are written: for x in list:, for i in 10: or while a < b:"
	case "try", "except", "catch", "finally", "raise", "throw": return "there is nothing to catch: what goes wrong is told, and the game goes on"
	case "await", "yield", "async": return "a function cannot stop and wait: connect the signal to another function, or use Flux.new().wait(2).call(self.name)"
	case "import", "include", "using", "require", "class", "class_name", "namespace", "package", "struct", "interface": return "each file is one class. The others are used through their scenes: Game.instantiate(\"enemy.nscn\")"
	case "enum": return "write each one: const WALK = 0. Or use texts, \"walk\""
	case "new": return "a node is made with Node2D.new(), and a whole scene with Game.instantiate(\"enemy.nscn\")"
	case "delete", "del", "destroy": return "a node goes away with node.queue_free(), and what is in a list with list.erase(x)"
	case "global", "nonlocal": return "the variables written outside the functions are already seen from all of them"
	case "end", "endif", "begin", "then", "fi", "done": return "a block begins with ':' and ends where its indentation does"
	case "echo", "puts", "printf", "println", "console", "Debug": return "to write something: print(\"text\", x)"
	case "onready": return "write @ready var x = $Child"
	case "export":  return "write @export var speed = 5.0"
	case "None", "nil", "NULL", "undefined", "nullptr": return "write null"
	case "True":    return "write true"
	case "False":   return "write false"
	case "this":    return "write self"
	case "elapsed", "Time", "OS": return "the seconds since the game began are Game.time"
	case "Vector2", "Vector2i", "vec2": return "write Vec2"
	case "Vector3", "Vector3i", "vec3": return "write Vec3"
	case "get_tree", "SceneTree": return "the game is called Game: Game.change_scene(\"menu.nscn\"), Game.paused, Game.quit()"
	case "preload", "load", "instance", "Instantiate", "PackedScene": return "a scene is brought with Game.instantiate(\"enemy.nscn\"), and a picture is only its path: texture = \"hero.png\""
	case "Timer", "sleep", "delay": return "to do something later: Flux.new().wait(2).call(self.name)"
	case "GetComponent": return "a node is taken with $Child or get_node(\"path\")"
	case "math", "Math", "Mathf": return "sin(x), sqrt(x), floor(x)... are called on their own"
	case "random", "Random", "rand", "rnd", "randint", "randrange", "rand_range": return "randf() gives something from 0.0 to 1.0, randi_range(1, 6) a whole number, and list.pick_random() one of a list"
	case "randomize": return "chance is another one each time. To have always the same: seed(7)"
	case "type", "isinstance", "is_instance_of": return "typeof(x) says what it is: \"int\", \"Vec2\", \"Sprite2D\"..."
	case "sorted", "reversed": return "list.sort() puts a list in order, and list.reverse() turns it around"
	case "enumerate", "zip": return "go by the places: for i in len(list):, and list[i] is what there is in each one"
	case "delta", "delta_time", "deltaTime", "dt": return "the seconds that a frame lasts are what _process(delta) is given: only it has them"
	}
	return ""
}

// The same for what is asked of a value or of a node: list.push(x), node.hide(). `owner` = what it is.
member_hint :: proc(owner, name: string) -> string {
	switch owner {
	case "Array":
		switch name {
		case "push", "add", "push_front", "unshift", "enqueue": return "list.append(x) puts something at the end, and list.insert(0, x) at the beginning"
		case "extend", "concat", "append_array", "add_range": return "two lists are joined with +: list + other"
		case "remove", "delete", "discard", "splice": return "list.erase(x) takes a value out, and list.remove_at(i) the one in that place"
		case "shift", "dequeue": return "list.pop_front() takes the first one out"
		case "index", "indexOf", "index_of": return "list.find(x) says in which place it is, or -1"
		case "contains", "includes", "include": return "x in list says it"
		case "length", "len", "Count", "Length": return "len(list) says how many there are"
		case "copy", "clone": return "list.duplicate() makes another one"
		case "first", "last", "peek", "top": return "list[0] is the first one, and list[-1] the last one"
		case "map", "filter", "forEach", "for_each", "each", "reduce": return "go over it with for x in list:, and put what you want in another one"
		case "max", "min": return "max(list) and min(list) say it"
		}
	case "String":
		switch name {
		case "join": return "it is the list who joins: list.join(\", \")"
		case "format", "sprintf": return "texts are joined with +: \"Points: \" + str(points)"
		case "startswith", "startsWith": return "text.begins_with(\"a\") says it"
		case "endswith", "endsWith": return "text.ends_with(\"a\") says it"
		case "lower", "toLowerCase", "toLower": return "text.to_lower() gives it"
		case "upper", "toUpperCase", "toUpper": return "text.to_upper() gives it"
		case "index", "indexOf", "rfind": return "text.find(\"a\") says in which place it is, or -1"
		case "len", "Length", "size": return "len(text) says how many letters it has"
		case "trim", "strip_edges": return "text.strip() takes the spaces at both ends away"
		case "isdigit", "isnumeric", "is_valid_int", "is_valid_float": return "text.to_int() gives the number, or 0"
		}
	case "Dict":
		switch name {
		case "items", "entries", "iteritems": return "for key in dict: gives each key, and dict[key] what it has"
		case "pop", "remove", "delete": return "dict.erase(\"key\") takes it out"
		case "contains", "has_key", "containsKey", "ContainsKey", "includes": return "\"key\" in dict says it"
		case "length", "len", "Count": return "len(dict) says how many there are"
		case "update", "merge", "add", "set", "put": return "each thing is put with its key: dict[\"key\"] = value"
		case "copy", "clone": return "dict.duplicate() makes another one"
		}
	case "Vec2", "Vec3":
		switch name {
		case "magnitude", "mag", "len", "size": return "its length() says it"
		case "unit", "dir", "direction": return "its normalized() gives it"
		}
	case "Input":
		switch name {
		case "get_key", "is_key_down", "is_key_held", "GetKey", "GetKeyDown", "key_pressed": return "Input.is_key_pressed(\"A\") says it"
		case "is_action_down", "is_action_held", "GetButton", "GetButtonDown", "action_pressed": return "Input.is_action_pressed(\"jump\") says it, and is_action_just_pressed only when it begins"
		case "GetAxis", "GetAxisRaw", "get_direction": return "Input.get_vector(\"ui_left\", \"ui_right\", \"ui_up\", \"ui_down\") gives it"
		}
	case "Game":
		switch name {
		case "exit", "close", "stop", "end": return "Game.quit() closes it"
		case "load_scene", "goto_scene", "go_to", "set_scene", "LoadScene", "change_scene_to_file", "reload_scene", "restart": return "Game.change_scene(\"menu.nscn\") goes to a scene, also to the same one again"
		case "wait", "delay", "sleep", "after", "create_timer": return "to do something later: Flux.new().wait(2).call(self.name)"
		case "delta", "get_delta", "delta_time": return word_hint("delta")
		case "pause", "unpause", "resume": return "write Game.paused = true, or false"
		case "time_scale", "timeScale": return "write Game.speed = 0.5"
		}
	case "Audio":
		switch name {
		case "play_sound", "playSound", "play_sfx", "PlayOneShot": return "Audio.play(\"jump.wav\") plays it"
		}
	case: // a node
		switch name {
		case "free", "destroy", "Destroy", "delete", "remove", "kill", "dispose", "die", "remove_from_parent": return "queue_free() takes it out of the game"
		case "hide", "show", "set_active", "SetActive", "setVisible", "is_shown": return "write visible = false, or true"
		case "find_node", "find_child", "find", "get_node_or_null", "getChildByName", "GetChild", "Find": return "a node is taken with $Child or get_node(\"path\")"
		case "get_child", "child": return "get_children()[0] is the first one"
		case "connect", "disconnect": return "it is the signal who does it: pressed.connect(self.on_pressed)"
		case "emit_signal", "emit": return "a signal is sent with its own name: hit.emit()"
		case "call_deferred", "set_deferred", "defer": return "do it right now: here nothing breaks because of that"
		case "add_node", "addChild", "AddChild", "append_child", "append", "add": return "add_child(node) puts it inside"
		case "get_viewport", "get_window", "get_viewport_rect", "screen_size": return "Game.screen_size says how big what is seen is"
		case "move", "move_to", "moveTo": return "write position += Vec2(5, 0), or take it there little by little: Game.tween(self, \"position\", to, 1.0)"
		case "wait", "set_timeout", "start_coroutine", "StartCoroutine", "Invoke", "schedule": return word_hint("Timer")
		}
		return word_hint(name)
	}
	return ""
}
