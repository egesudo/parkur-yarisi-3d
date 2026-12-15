@tool
class_name Barricade
extends RigidBody3D
## Free-standing barricade panel. Light enough to be knocked over by a runner, heavy
## enough to cost speed. Resets itself after lying on the ground for `reset_time`.

@export var reset_time := 5.0

var _home: Transform3D
var _down_time := 0.0
var _reset_pending := false


func _ready() -> void:
	mass = 22.0
	collision_layer = Layers.OBSTACLE
	collision_mask = Layers.OBSTACLE_MASK
	physics_material_override = SurfaceLibrary.get_material(&"wood")
	set_meta(&"surface", &"wood")
	PropBuilder.build(self, "obstacles/barricade", PropBuilder.CollisionMode.BOX)
	_home = transform
	can_sleep = true


func _physics_process(delta: float) -> void:
	if Engine.is_editor_hint():
		return
	var tipped := global_basis.y.dot(Vector3.UP) < 0.6 or global_position.y < _home.origin.y - 3.0
	_down_time = _down_time + delta if tipped else 0.0
	if _down_time > reset_time:
		_down_time = 0.0
		_reset_pending = true
		sleeping = false


func _integrate_forces(s: PhysicsDirectBodyState3D) -> void:
	if _reset_pending:
		_reset_pending = false
		var parent_xf: Transform3D = (get_parent() as Node3D).global_transform if get_parent() is Node3D else Transform3D.IDENTITY
		s.transform = parent_xf * _home
		s.linear_velocity = Vector3.ZERO
		s.angular_velocity = Vector3.ZERO
