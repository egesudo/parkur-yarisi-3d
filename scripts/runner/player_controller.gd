class_name PlayerController
extends Node
## Reads keyboard / gamepad input and drives the parent RunnerBody.
## Movement is relative to the camera (free-run control scheme).

@export var camera_path: NodePath

var body: RunnerBody
var camera: Node3D


func _ready() -> void:
	body = get_parent() as RunnerBody
	if not camera_path.is_empty():
		camera = get_node_or_null(camera_path)


func _physics_process(_delta: float) -> void:
	if body == null:
		return
	var raw := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var basis := Basis()
	if camera:
		basis = Basis(Vector3.UP, camera.global_rotation.y)
	# camera looks down -Z: "forward" input (raw.y < 0) -> -Z of the camera yaw
	var dir := basis * Vector3(raw.x, 0.0, raw.y)
	body.input_move = dir.limit_length(1.0)
	body.input_sprint = Input.is_action_pressed("sprint")
	body.input_jump_held = Input.is_action_pressed("jump")
	if Input.is_action_just_pressed("jump"):
		body.request_jump()
	if Input.is_action_just_pressed("slide"):
		body.request_slide()
	if Input.is_action_just_pressed("respawn"):
		body.respawn()
