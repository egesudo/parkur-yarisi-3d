extends CanvasLayer
## F3: physics debug read-out (speed, state, ground surface, friction, FOV) + controls.

@export var runner_path: NodePath
@export var camera_path: NodePath

var runner: RunnerBody
var cam: FollowCamera
@onready var _label: Label = $Panel/Label


func _ready() -> void:
	runner = get_node_or_null(runner_path)
	cam = get_node_or_null(camera_path)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("toggle_debug"):
		visible = not visible


func _process(_delta: float) -> void:
	if runner == null or not visible:
		return
	var v := runner.linear_velocity
	_label.text = "\n".join([
		"Hız (yatay): %.1f m/s   dikey: %.1f m/s" % [runner.planar_speed, v.y],
		"Durum: %s   yerde: %s" % [runner.get_state_name(), "evet" if runner.is_grounded else "hayır"],
		"Zemin: %s   sürtünme μ=%.2f" % [runner.ground_surface, runner.ground_friction],
		"FOV: %.0f   sarsıntı: %.2f" % [cam.camera.fov if cam else 0.0, cam.trauma if cam else 0.0],
		"Son darbe gücü: %.2f" % runner.last_impact_strength,
		"",
		"WASD hareket · Shift sprint · Space zıpla · Ctrl/C kay",
		"Fare kamera · R yeniden doğ · Esc fareyi bırak · F3 bu panel",
	])
