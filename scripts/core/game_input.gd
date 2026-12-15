extends Node
## Registers the game's input actions at startup (keyboard + gamepad), so the
## project works without hand-editing the Input Map. Actions already defined in
## Project Settings > Input Map are left untouched, so you can rebind there.

const KEYS := {
	"move_forward": [KEY_W, KEY_UP],
	"move_back": [KEY_S, KEY_DOWN],
	"move_left": [KEY_A, KEY_LEFT],
	"move_right": [KEY_D, KEY_RIGHT],
	"jump": [KEY_SPACE],
	"sprint": [KEY_SHIFT],
	"slide": [KEY_CTRL, KEY_C],
	"boost": [KEY_E],
	"skip": [KEY_SPACE, KEY_ENTER, KEY_ESCAPE],
	"respawn": [KEY_R],
	"toggle_debug": [KEY_F3],
	"cycle_quality": [KEY_F4],
	"pause": [KEY_ESCAPE, KEY_P],
	"camera_toggle": [KEY_C],
	"restart": [KEY_ENTER, KEY_KP_ENTER],
}

const PAD_BUTTONS := {
	"jump": [JOY_BUTTON_A],
	"slide": [JOY_BUTTON_B],
	"boost": [JOY_BUTTON_Y, JOY_BUTTON_RIGHT_SHOULDER],
	"skip": [JOY_BUTTON_A, JOY_BUTTON_START],
	"sprint": [JOY_BUTTON_LEFT_STICK],
	"respawn": [JOY_BUTTON_BACK],
	"camera_toggle": [JOY_BUTTON_RIGHT_STICK],
	"pause": [JOY_BUTTON_START],
}

const PAD_AXES := {
	"move_forward": [JOY_AXIS_LEFT_Y, -1.0],
	"move_back": [JOY_AXIS_LEFT_Y, 1.0],
	"move_left": [JOY_AXIS_LEFT_X, -1.0],
	"move_right": [JOY_AXIS_LEFT_X, 1.0],
}


func _enter_tree() -> void:
	register_actions()


static func register_actions() -> void:
	for action in KEYS:
		if InputMap.has_action(action):
			continue
		InputMap.add_action(action, 0.2)
		for k in KEYS[action]:
			var ev := InputEventKey.new()
			ev.physical_keycode = k
			InputMap.action_add_event(action, ev)
		for b in PAD_BUTTONS.get(action, []):
			var jb := InputEventJoypadButton.new()
			jb.button_index = b
			InputMap.action_add_event(action, jb)
		if PAD_AXES.has(action):
			var jm := InputEventJoypadMotion.new()
			jm.axis = PAD_AXES[action][0]
			jm.axis_value = PAD_AXES[action][1]
			InputMap.action_add_event(action, jm)
