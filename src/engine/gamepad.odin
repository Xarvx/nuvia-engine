package engine

import "core:strings"
import SDL "vendor:sdl2"

// Mouse buttons and gamepads as input actions. They live in spare slots of the keyboard table (keys_now / keys_prev), so
// the edge detection of is_action_just_pressed() works for them like for any key:
//   400..404  Mouse Left, Mouse Right, Mouse Middle, Mouse X1, Mouse X2
//   410..424  Pad A, Pad B, Pad X, Pad Y, Pad Back, Pad Guide, Pad Start, Pad LS, Pad RS, Pad LB, Pad RB, Pad Up/Down/Left/Right
//   430..439  Pad LStick Left/Right/Up/Down, Pad RStick Left/Right/Up/Down, Pad LT, Pad RT  (analog: Input.get_axis uses the value)
// Names in project.nuvia: `input.jump = Space, Pad A, Mouse Left`.

PSEUDO_MOUSE :: 400
PSEUDO_PAD   :: 410
PSEUDO_AXIS  :: 430
PAD_DEADZONE :: f32(0.2) // how far a stick has to go to count at all: worn ones never rest at the centre
MOUSE_BUTTONS :: [5]u32{SDL.BUTTON_LEFT, SDL.BUTTON_RIGHT, SDL.BUTTON_MIDDLE, SDL.BUTTON_X1, SDL.BUTTON_X2} // in the order of PSEUDO_NAMES

PSEUDO_NAMES := [?]string{
	"Mouse Left", "Mouse Right", "Mouse Middle", "Mouse X1", "Mouse X2", "", "", "", "", "",
	"Pad A", "Pad B", "Pad X", "Pad Y", "Pad Back", "Pad Guide", "Pad Start", "Pad LS", "Pad RS", "Pad LB", "Pad RB",
	"Pad Up", "Pad Down", "Pad Left", "Pad Right", "", "", "", "", "",
	"Pad LStick Left", "Pad LStick Right", "Pad LStick Up", "Pad LStick Down",
	"Pad RStick Left", "Pad RStick Right", "Pad RStick Up", "Pad RStick Down", "Pad LT", "Pad RT",
}

// A key name from project.nuvia (keyboard scancode name, mouse button or gamepad button); .UNKNOWN when it is none of them.
input_code :: proc(name: string) -> SDL.Scancode {
	for p, i in PSEUDO_NAMES { if p != "" && strings.equal_fold(p, name) { return SDL.Scancode(PSEUDO_MOUSE + i) } }
	return SDL.GetScancodeFromName(strings.clone_to_cstring(name, context.temp_allocator))
}

// The name shown for a code (the inverse of input_code).
input_code_name :: proc(sc: SDL.Scancode) -> string {
	i := int(sc) - PSEUDO_MOUSE
	if i >= 0 && i < len(PSEUDO_NAMES) && PSEUDO_NAMES[i] != "" { return PSEUDO_NAMES[i] }
	return string(SDL.GetScancodeName(sc))
}

// Which gamepad buttons / stick directions are active right now, indexed by code - PSEUDO_PAD (axes need > 60% so a drifting stick does not count).
pad_snapshot :: proc() -> (s: [30]bool) {
	for p in pads {
		for b in 0 ..< 15 { if SDL.GameControllerGetButton(p, SDL.GameControllerButton(b)) != 0 { s[b] = true } }
		stick :: proc(p: ^SDL.GameController, axis: SDL.GameControllerAxis) -> f32 { return f32(SDL.GameControllerGetAxis(p, axis)) / 32767 }
		lx, ly, rx, ry := stick(p, .LEFTX), stick(p, .LEFTY), stick(p, .RIGHTX), stick(p, .RIGHTY)
		vals := [10]f32{-lx, lx, -ly, ly, -rx, rx, -ry, ry, stick(p, .TRIGGERLEFT), stick(p, .TRIGGERRIGHT)}
		for v, i in vals { if v > 0.6 { s[PSEUDO_AXIS - PSEUDO_PAD + i] = true } }
	}
	return
}

is_axis_code :: proc(sc: SDL.Scancode) -> bool { return int(sc) >= PSEUDO_AXIS && int(sc) < PSEUDO_AXIS + 10 }

pads: [dynamic]^SDL.GameController
pad_axis: [10]f32 // strength 0..1 of the analog "keys" (PSEUDO_AXIS + i) this frame

pads_init :: proc() {
	if SDL.InitSubSystem({.GAMECONTROLLER}) != 0 { return } // no controller support: keyboard and mouse still work
}

pad_added :: proc(index: i32) {
	if SDL.IsGameController(index) == false { return }
	if pad := SDL.GameControllerOpen(index); pad != nil { append(&pads, pad) }
}

pad_removed :: proc(instance: i32) {
	for p, i in pads {
		if i32(SDL.JoystickInstanceID(SDL.GameControllerGetJoystick(p))) == instance {
			SDL.GameControllerClose(p)
			ordered_remove(&pads, i)
			return
		}
	}
}

// A stick without its centre: nothing inside `dead`, and from there to the edge it goes from 0 to 1, in any direction.
stick_shape :: proc(v: Vec2, dead: f32) -> Vec2 {
	l := linalg_len(v)
	return l <= dead || l == 0 ? {} : v / l * min((l - dead) / (1 - dead), 1)
}

// Fills the mouse/gamepad slots of keys_now. Called every frame after the keyboard state was copied.
pads_poll :: proc(keys: ^Key_Table, suppressed: bool) {
	pad_axis = {}
	if suppressed { return }
	m := SDL.GetMouseState(nil, nil)
	for b, i in MOUSE_BUTTONS { if m & (1 << (b - 1)) != 0 { keys[PSEUDO_MOUSE + i] = true } }
	if g.input.mouse_down { keys[PSEUDO_MOUSE] = true } // the first finger also drives the mouse button
	for p in pads {
		for b in 0 ..< 15 { if SDL.GameControllerGetButton(p, SDL.GameControllerButton(b)) != 0 { keys[PSEUDO_PAD + b] = true } }
		axis :: proc(p: ^SDL.GameController, a: SDL.GameControllerAxis) -> f32 { return f32(SDL.GameControllerGetAxis(p, a)) / 32767 }
		l := stick_shape({axis(p, .LEFTX), axis(p, .LEFTY)}, PAD_DEADZONE)
		r := stick_shape({axis(p, .RIGHTX), axis(p, .RIGHTY)}, PAD_DEADZONE)
		lt := stick_shape({axis(p, .TRIGGERLEFT), 0}, 0.05).x
		rt := stick_shape({axis(p, .TRIGGERRIGHT), 0}, 0.05).x
		for v, i in ([10]f32{-l.x, l.x, -l.y, l.y, -r.x, r.x, -r.y, r.y, lt, rt}) {
			pad_axis[i] = max(pad_axis[i], v)
			if v >= VIRT_PRESS_THRESHOLD { keys[PSEUDO_AXIS + i] = true }
		}
	}
}
