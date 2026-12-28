package engine

import "core:fmt"
import "core:strings"
import SDL "vendor:sdl2"
import ks "../kscript"

// What the keyboard, the mouse, the fingers, the gamepads and the on-screen controls are doing (docs/INPUT.md). Each frame
// keeps what was down in the one before, so "just pressed" is to compare both. Gamepads: gamepad.odin. Controls: touch_controls.odin.

Key_Table :: [SDL.NUM_SCANCODES]bool // by scancode; gamepad.odin says which places are mouse and gamepad buttons

Mouse_Mode :: enum {
	Visible,
	Hidden,
	Confined, // it cannot leave the window
	Captured, // hidden, and it moves without end: mouse_delta
}
MOUSE_MODE_NAMES := [Mouse_Mode]string{.Visible = "visible", .Hidden = "hidden", .Confined = "confined", .Captured = "captured"}

Input_State :: struct {
	keys_prev: Key_Table,
	keys_now:  Key_Table,
	keys_tap:  Key_Table, // went down since the last poll: a tap shorter than a frame is not lost
	// Edges for _physics_process: "before" is the last step, not the last frame. A frame without steps (more fps than
	// steps) would otherwise swallow a key press ("I can't jump").
	phys_keys_prev:  Key_Table,
	phys_mouse_prev: bool,
	phys_virt_prev:  [dynamic]Virt_Action,
	// what was down in frames without a step: the next one still gets to see it
	phys_keys_tap:  Key_Table,
	phys_mouse_tap: bool,
	phys_virt_tap:  [dynamic]Virt_Action,
	in_physics: bool,
	mouse_pos:   Vec2, // in the pixels of the game
	mouse_delta: Vec2, // movement since the last frame (works while the mouse is captured)
	mouse_down:  bool,
	mouse_prev:  bool,
	mouse_fresh: bool, // went down since the last poll
	mouse_lift:  bool, // ... and up again too: the release waits for the next frame (see mouse_button)
	mouse_taken, mouse_taken_prev: bool, // a control has that click: for the game the button is not down
	mouse_mode:  Mouse_Mode,
	virt_now:   [dynamic]Virt_Action, // actions held by on-screen controls this frame
	virt_prev:  [dynamic]Virt_Action,
	touches:    [MAX_TOUCHES]Touch,
	keys_used:  Key_Table, // the ones that a Menu has taken: until they go up they are not down for anybody else
	codes:      map[string]SDL.Scancode, // names of keys that a script has asked for
	asked:      map[string]bool,         // the same with the actions
	esc_heard:  int, // frames that it still counts that somebody has looked at Esc (phone_back)
}

MAX_TOUCHES :: 10

// One finger. Its place in the list (0 = first finger down) is what scripts use as the touch index.
Touch :: struct {
	active:   bool, // finger down, or lifted this frame
	id:       i64,  // SDL finger id
	pos:      Vec2, // in the pixels of the game
	down:     bool,
	pressed:  bool, // went down since the last poll
	released: bool, // went up since the last poll
	lift:     bool, // went down AND up since the last poll: the release waits for the next frame
	taken:    bool, // a control has it
}

// ---------------- actions ----------------

Action_Binding :: struct { name: string, keys: []SDL.Scancode, own: bool }
DEFAULT_ACTIONS :: [?]Action_Binding{
	{"ui_left",   {.LEFT, .A, SDL.Scancode(PSEUDO_PAD + 13), SDL.Scancode(PSEUDO_AXIS + 0)}, false},  // Pad Left, Pad LStick Left
	{"ui_right",  {.RIGHT, .D, SDL.Scancode(PSEUDO_PAD + 14), SDL.Scancode(PSEUDO_AXIS + 1)}, false},
	{"ui_up",     {.UP, .W, SDL.Scancode(PSEUDO_PAD + 11), SDL.Scancode(PSEUDO_AXIS + 2)}, false},
	{"ui_down",   {.DOWN, .S, SDL.Scancode(PSEUDO_PAD + 12), SDL.Scancode(PSEUDO_AXIS + 3)}, false},
	{"ui_accept", {.RETURN, .SPACE, SDL.Scancode(PSEUDO_PAD + 0)}, false}, // Pad A
	{"ui_cancel", {.ESCAPE, SDL.Scancode(PSEUDO_PAD + 1)}, false},         // Pad B
}

actions: [dynamic]Action_Binding

// The ui_* ones, then the project's `input.<name>` lines: the same name replaces the default, a new name adds an action.
actions_setup :: proc(p: Project) {
	for a in actions { if a.own { delete(a.keys); delete(a.name) } }
	clear(&actions)
	for a in DEFAULT_ACTIONS { append(&actions, a) }
	for def in p.inputs {
		keys := make([dynamic]SDL.Scancode)
		for k in def.keys {
			if sc := input_code(k); sc != .UNKNOWN { append(&keys, sc) } else { warn("project.nuvia: input.%s: there is no key '%s'%s", def.name, k, ks.did_you_mean(k, key_names())) }
		}
		found := false
		for &a in actions { if a.name == def.name { if a.own { delete(a.keys) } else { a.name = strings.clone(a.name) }; a.keys, a.own, found = keys[:], true, true } }
		if !found { append(&actions, Action_Binding{strings.clone(def.name), keys[:], true}) }
	}
	if g != nil { clear(&g.input.asked) }
}

// The default keys of a built-in action (the editor shows them when the project does not override it).
default_action_keys :: proc(name: string) -> []string {
	for a in DEFAULT_ACTIONS {
		if a.name == name {
			out := make([dynamic]string, context.temp_allocator)
			for k in a.keys { append(&out, input_code_name(k)) }
			return out[:]
		}
	}
	return nil
}

// The same name; the first time that a script uses it, if nothing can press that action, it is told.
known_action :: proc(name: string) -> string {
	if name in g.input.asked { return name }
	g.input.asked[strings.clone(name)] = true
	if name == "click" { return name }
	names := action_names()
	for n in names { if n == name { return name } }
	warn("there is no action '%s'%s. Actions are in project.nuvia (input.%s = Space, Pad A), or in a TouchButton or a Joystick", name, ks.did_you_mean(name, names), name)
	return name
}

// Those of the keys, and those of the buttons and sticks of the screen.
action_names :: proc() -> []string {
	names := make([dynamic]string, context.temp_allocator)
	append(&names, "click")
	for a in actions { append(&names, a.name) }
	control_actions(&names)
	return names[:]
}

// Is the action down now / was it down before? "Before" is the last frame, or the last step inside _physics_process.
action_state :: proc(name: string, before: bool) -> bool {
	in_ := &g.input
	if action_state_keys(name, before) { return true }
	if before { return virt_find(in_.in_physics ? in_.phys_virt_prev[:] : in_.virt_prev[:], name) >= VIRT_PRESS_THRESHOLD }
	return virt_find(in_.virt_now[:], name) >= VIRT_PRESS_THRESHOLD || in_.in_physics && virt_find(in_.phys_virt_tap[:], name) >= VIRT_PRESS_THRESHOLD
}

action_state_keys :: proc(name: string, before: bool) -> bool {
	in_ := &g.input
	table := !before ? &in_.keys_now : in_.in_physics ? &in_.phys_keys_prev : &in_.keys_prev
	tap := in_.in_physics && !before
	for a in actions {
		if a.name != name { continue }
		for k in a.keys {
			if k == .ESCAPE { in_.esc_heard = ESC_HEARD }
			if table[k] || tap && in_.phys_keys_tap[k] { return true }
		}
	}
	if name == "click" {
		if before { return in_.in_physics ? in_.phys_mouse_prev : in_.mouse_prev && !in_.mouse_taken_prev }
		return in_.mouse_down && !in_.mouse_taken || tap && in_.phys_mouse_tap
	}
	return false
}
action_down :: proc(name: string) -> bool { return action_state(name, false) }
action_just_pressed :: proc(name: string) -> bool { return action_state(name, false) && !action_state(name, true) }
action_just_released :: proc(name: string) -> bool { return !action_state(name, false) && action_state(name, true) }

// How much, from 0 to 1: a key is all or nothing; sticks, triggers and on-screen joysticks go little by little.
action_strength :: proc(name: string) -> f32 {
	s := virt_find(g.input.virt_now[:], name)
	for a in actions {
		if a.name != name { continue }
		for k in a.keys { s = max(s, is_axis_code(k) ? pad_axis[int(k) - PSEUDO_AXIS] : (code_down(k) ? 1 : 0)) }
	}
	return name == "click" && action_state_keys(name, false) ? 1 : s
}

// ---------------- keys ----------------

// A key, or a button of the mouse or of a gamepad: is it down?
code_down :: proc(sc: SDL.Scancode) -> bool {
	if sc == .ESCAPE { g.input.esc_heard = ESC_HEARD }
	return g.input.keys_now[sc] || g.input.in_physics && g.input.phys_keys_tap[sc]
}

key_down :: proc(name: string) -> bool {
	sc, known := g.input.codes[name]
	if !known {
		sc = input_code(name)
		g.input.codes[strings.clone(name)] = sc
		if sc == .UNKNOWN { warn("there is no key '%s'%s", name, ks.did_you_mean(name, key_names())) }
	}
	return sc != .UNKNOWN && code_down(sc)
}

key_names :: proc() -> []string {
	names := make([dynamic]string, context.temp_allocator)
	for sc in 0 ..< PSEUDO_MOUSE { if s := string(SDL.GetScancodeName(SDL.Scancode(sc))); s != "" { append(&names, s) } }
	for s in PSEUDO_NAMES { if s != "" { append(&names, s) } }
	return names[:]
}

// ---------------- mouse and fingers ----------------

mouse_mode_set :: proc(mode: Mouse_Mode) {
	g.input.mouse_mode = mode
	if g.window == nil { return }
	SDL.ShowCursor(mode == .Visible || mode == .Confined ? 1 : 0)
	SDL.SetWindowGrab(g.window, mode == .Confined || mode == .Captured)
	SDL.SetRelativeMouseMode(SDL.bool(mode == .Captured))
}

// IMPORTANT: once SDL_RenderSetLogicalSize is active, SDL's renderer event watcher rewrites every mouse event
// (x/y) and finger event (normalized x/y) IN PLACE into logical-viewport coordinates before we see them. Converting
// them again (RenderWindowToLogical) double-applies the letterbox: it is invisible when the window has the game's
// aspect ratio (desktop) but on a 19.5:9 phone it pushes touches away from the screen centre, so buttons only
// reacted on their outer half. Events are therefore used as delivered.
logical_size :: proc() -> Vec2 {
	if g.renderer != nil && !g.edit_mode { return {f32(g.project.width), f32(g.project.height)} }
	w, h: i32 = 1, 1
	if g.window != nil { SDL.GetWindowSize(g.window, &w, &h) }
	return {f32(w), f32(h)}
}

touch_slot :: proc(id: i64, create: bool) -> int {
	for &t, i in g.input.touches { if t.active && t.id == id { return i } }
	if !create { return -1 }
	for &t, i in g.input.touches { if !t.active { t = {active = true, id = id}; return i } }
	return -1
}

// A quick tap can go down and up between two polls. Reading only the final state would lose it, so such a press stays
// down for one whole frame and the release is applied by the next input_begin_frame. The same goes for fingers.
mouse_button :: proc(down: bool) {
	if down {
		g.input.mouse_down, g.input.mouse_fresh, g.input.mouse_lift = true, true, false
	} else if g.input.mouse_fresh {
		g.input.mouse_lift = true
	} else {
		g.input.mouse_down = false
	}
}

// Start of a frame, before its events: this frame's state becomes "previous" and delayed releases are applied.
input_begin_frame :: proc() {
	g.input.mouse_prev, g.input.mouse_taken_prev = g.input.mouse_down, g.input.mouse_taken
	if g.input.mouse_lift { g.input.mouse_down = false }
	g.input.mouse_taken &&= g.input.mouse_down
	g.input.mouse_fresh, g.input.mouse_lift = false, false
	g.input.mouse_delta = {}
	for &t in g.input.touches {
		t.pressed, t.released = false, false
		if t.active && !t.down { t.active = false } // lifted last frame: free the slot
		if t.lift { t.down, t.released, t.lift = false, true, false }
	}
}

// Applies a finger event (normalized 0..1 window coordinates). The first finger also drives the mouse so
// every game that handles clicks works on touch screens without extra code.
input_finger :: proc(kind: SDL.EventType, id: i64, nx, ny: f32) {
	pos := Vec2{nx, ny} * logical_size()
	slot := touch_slot(id, kind == .FINGERDOWN)
	if slot < 0 { return }
	t := &g.input.touches[slot]
	t.pos = pos
	#partial switch kind {
	case .FINGERDOWN: t.down, t.pressed, t.lift = true, true, false
	case .FINGERUP:
		if t.pressed { t.lift = true } else { t.down, t.released = false, true }
	}
	if slot == 0 {
		g.input.mouse_pos = pos
		if kind != .FINGERMOTION { mouse_button(kind == .FINGERDOWN) }
	}
}

// ---------------- the Back button of a phone ----------------

ESC_HEARD :: 30 // frames: a _physics_process does not run in all of them

// For the game it is the Esc key.
phone_back :: proc(down: ^Key_Table) { down[SDL.Scancode.ESCAPE] |= down[SDL.Scancode.AC_BACK] }

// If nobody in the game looks at Esc it does the same as in any other app: it goes out of this one.
// To be asked once per frame, after the scripts.
phone_back_out :: proc() -> bool {
	in_ := &g.input
	heard := in_.esc_heard > 0
	in_.esc_heard = max(in_.esc_heard - 1, 0)
	return !heard && in_.keys_now[SDL.Scancode.AC_BACK] && !in_.keys_prev[SDL.Scancode.AC_BACK]
}

// ---------------- each frame ----------------

poll_events :: proc() {
	in_ := &g.input
	when ODIN_PLATFORM_SUBTARGET == .Android { if phone_back_out() { SDL.AndroidBackButton() } }
	in_.keys_prev = in_.keys_now
	in_.keys_tap = {}
	virt_rotate()
	input_begin_frame()
	e: SDL.Event
	for SDL.PollEvent(&e) {
		if konsole_event(&e) { continue }
		#partial switch e.type {
		case .QUIT: g.running = false
		case .APP_DIDENTERBACKGROUND: g.paused = true; audio_follow(); save_write() // the system may close it without a word
		case .APP_DIDENTERFOREGROUND: g.paused = false; audio_follow()
		case .APP_TERMINATING: g.running = false; save_write()
		case .RENDER_DEVICE_RESET: g.renderer_lost = true
		case .WINDOWEVENT:
			#partial switch e.window.event {
			case .MINIMIZED: g.minimized = true
			case .RESTORED, .MAXIMIZED, .SHOWN, .EXPOSED: g.minimized = false
			}
		case .KEYDOWN:
			// Ctrl+Alt+L: next language (then the pseudo-language xx). Only while developing: a game exported with a pack ignores it.
			if e.key.keysym.sym == .L && .LCTRL in e.key.keysym.mod && .LALT in e.key.keysym.mod && vfs.pack == nil { next_language(); continue }
			if e.key.repeat == 0 && e.key.keysym.scancode != .UNKNOWN { in_.keys_tap[e.key.keysym.scancode] = true }
		case .AUDIODEVICEADDED, .AUDIODEVICEREMOVED: if e.adevice.iscapture == 0 { audio_device_changed(e.type == .AUDIODEVICEADDED, e.adevice.which) }
		case .CONTROLLERDEVICEADDED:   pad_added(e.cdevice.which)
		case .CONTROLLERDEVICEREMOVED: pad_removed(e.cdevice.which)
		case .CONTROLLERBUTTONDOWN: if e.cbutton.button < 15 { in_.keys_tap[PSEUDO_PAD + int(e.cbutton.button)] = true }
		case .MOUSEBUTTONDOWN:
			if e.button.button == SDL.BUTTON_LEFT { mouse_button(true) }
			for b, i in MOUSE_BUTTONS { if u8(b) == e.button.button { in_.keys_tap[PSEUDO_MOUSE + i] = true } }
		case .MOUSEBUTTONUP:   if e.button.button == SDL.BUTTON_LEFT { mouse_button(false) }
		case .MOUSEMOTION:
			in_.mouse_pos = {f32(e.motion.x), f32(e.motion.y)}
			in_.mouse_delta += {f32(e.motion.xrel), f32(e.motion.yrel)}
		case .FINGERDOWN, .FINGERUP, .FINGERMOTION:
			input_finger(e.type, i64(e.tfinger.fingerId), e.tfinger.x, e.tfinger.y)
		}
	}
	state := SDL.GetKeyboardState(nil)
	down: Key_Table
	for i in 0 ..< int(SDL.NUM_SCANCODES) { down[i] = (state[i] != 0 || in_.keys_tap[i]) && !kon.open }
	pads_poll(&down, kon.open)
	when ODIN_PLATFORM_SUBTARGET == .Android { phone_back(&down) }
	keys_take(&down)
	if kon.open { in_.mouse_down = false }
}

// What is down in this frame.
keys_take :: proc(down: ^Key_Table) {
	in_ := &g.input
	for d, i in down {
		in_.keys_used[i] &&= d
		in_.keys_now[i] = d && !in_.keys_used[i]
	}
}

// The keys that are pressing an action are only for who asks for it: the one that chooses "Go on" in a menu does not make the hero jump.
keys_use :: proc(action: string) {
	for a in actions { if a.name == action { for k in a.keys { code_use(k) } } }
}

code_use :: proc(sc: SDL.Scancode) { if in_ := &g.input; in_.keys_now[sc] { in_.keys_used[sc], in_.keys_now[sc] = true, false } }

// Are any of them still down?
keys_used :: proc(action: string) -> bool {
	for a in actions { if a.name == action { for k in a.keys { if g.input.keys_used[k] { return true } } } }
	return false
}

@(private = "file")
next_language :: proc() {
	codes := i18n.codes
	if len(codes) == 0 { return }
	next := codes[0]
	if i18n.locale != PSEUDO_LOCALE { for c, i in codes { if c == i18n.locale { next = i + 1 < len(codes) ? codes[i + 1] : PSEUDO_LOCALE } } }
	fmt.printfln("[language] %s", next)
	i18n_set_locale(next)
}

// A physics step has seen the input: from now on it is "before".
phys_input_seen :: proc() {
	in_ := &g.input
	for k in 0 ..< len(in_.keys_now) { in_.phys_keys_prev[k] = in_.keys_now[k] || in_.phys_keys_tap[k] }
	in_.phys_mouse_prev = in_.mouse_down && !in_.mouse_taken || in_.phys_mouse_tap
	in_.phys_virt_prev, in_.phys_virt_tap = in_.phys_virt_tap, in_.phys_virt_prev
	virt_add(&in_.phys_virt_prev, in_.virt_now[:])
	virt_clear(&in_.phys_virt_tap)
	in_.phys_keys_tap, in_.phys_mouse_tap = {}, false
}

// A frame without physics steps: keeps what is down for the next one.
phys_input_keep :: proc() {
	in_ := &g.input
	for k in 0 ..< len(in_.keys_now) { in_.phys_keys_tap[k] |= in_.keys_now[k] }
	in_.phys_mouse_tap |= in_.mouse_down && !in_.mouse_taken
	virt_add(&in_.phys_virt_tap, in_.virt_now[:])
}
