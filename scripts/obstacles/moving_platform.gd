@tool
class_name MovingPlatform
extends AnimatableBody3D
## Kinematic platform moving on a sine path. Its velocity is exposed through
## get_surface_velocity() so runners standing on it are carried along (the runner's
## traction works relative to the ground velocity).

@export var asset_id := "environment/platform"
@export var move_offset := Vector3(4, 0, 0)   ## amplitude (local)
@export var period := 4.0
@export var phase := 0.0                      ## radians

var _origin: Vector3
var _t := 0.0
var _velocity := Vector3.ZERO


func _ready() -> void:
	sync_to_physics = true
	collision_layer = Layers.WORLD
	collision_mask = 0
	physics_material_override = SurfaceLibrary.get_material(&"normal")
	PropBuilder.build(self, asset_id, PropBuilder.CollisionMode.BOX)
	_origin = position
	_apply(0.0)


func _physics_process(delta: float) -> void:
	if Engine.is_editor_hint():
		return
	_t += delta
	var before := global_position
	_apply(_t)
	_velocity = (global_position - before) / maxf(delta, 1e-5)


func _apply(t: float) -> void:
	position = _origin + basis * (move_offset * sin(TAU * t / period + phase))


func get_surface_velocity(_point: Vector3) -> Vector3:
	return _velocity


## Where the platform centre will be in `dt` seconds (used by the AI to time jumps).
func predict_position(dt: float) -> Vector3:
	var p := _origin + basis * (move_offset * sin(TAU * (_t + dt) / period + phase))
	return (get_parent() as Node3D).global_transform * p if get_parent() is Node3D else p
