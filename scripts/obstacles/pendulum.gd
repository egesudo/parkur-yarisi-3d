@tool
class_name Pendulum
extends Node3D
## Swinging hammer on a real hinge (HingeJoint3D, axis = track direction Z).
## Gravity does the swinging; a small "pump" torque near the bottom of the arc keeps the
## amplitude at `amplitude_deg` (it only replaces energy lost to damping / hits).

@export var amplitude_deg := 62.0
@export var start_angle_deg := 62.0        ## sign = starting side (phase)
@export var hammer_mass := 260.0
@export var pivot_height := 7.2
@export var pump_gain := 25000.0

var hammer: RigidBody3D
var _frame: StaticBody3D
var _joint: HingeJoint3D
const ARM_LENGTH := 5.9                    ## pivot -> hammer head centre


func _ready() -> void:
	_build()


func _build() -> void:
	for c in get_children():
		c.queue_free()
	_frame = StaticBody3D.new()
	_frame.name = "Frame"
	add_child(_frame)
	PropBuilder.build(_frame, "obstacles/pendulum_frame", PropBuilder.CollisionMode.TRIMESH)

	hammer = RigidBody3D.new()
	hammer.name = "Hammer"
	hammer.mass = hammer_mass
	hammer.can_sleep = false
	hammer.collision_layer = Layers.OBSTACLE
	hammer.collision_mask = Layers.RUNNER | Layers.OBSTACLE
	hammer.angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	hammer.angular_damp = 0.0
	hammer.linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	hammer.linear_damp = 0.0
	hammer.position = Vector3(0, pivot_height, 0)
	hammer.rotation = Vector3(0, 0, deg_to_rad(start_angle_deg))
	add_child(hammer)
	PropBuilder.build(hammer, "obstacles/pendulum_hammer", PropBuilder.CollisionMode.NONE)
	var head := CylinderShape3D.new()
	head.radius = 0.65
	head.height = 2.0
	var cs := CollisionShape3D.new()
	cs.shape = head
	cs.transform = Transform3D(Basis(Vector3.FORWARD, PI * 0.5), Vector3(0, -ARM_LENGTH, 0))
	hammer.add_child(cs)
	var rod := CapsuleShape3D.new()
	rod.radius = 0.1
	rod.height = 5.2
	var cs2 := CollisionShape3D.new()
	cs2.shape = rod
	cs2.position = Vector3(0, -2.65, 0)
	hammer.add_child(cs2)

	_joint = HingeJoint3D.new()
	_joint.name = "Hinge"
	_joint.position = Vector3(0, pivot_height, 0)   # hinge axis = joint's local Z = track direction
	add_child(_joint)
	_joint.node_a = _joint.get_path_to(_frame)
	_joint.node_b = _joint.get_path_to(hammer)


func current_angle() -> float:
	if hammer == null:
		return 0.0
	var down := -hammer.global_basis.y
	return atan2(down.x, -down.y)


func _physics_process(_delta: float) -> void:
	if Engine.is_editor_hint() or hammer == null:
		return
	var th := current_angle()
	var w := hammer.angular_velocity.z
	# amplitude estimate from energy (point-mass approximation): cos A = cos th - w^2 L / 2g
	var g := 9.81
	var cos_a := clampf(cos(th) - w * w * ARM_LENGTH / (2.0 * g), -1.0, 1.0)
	var amp := acos(cos_a)
	var err := deg_to_rad(amplitude_deg) - amp
	if absf(th) < 0.35 and absf(w) > 0.05:
		hammer.apply_torque(Vector3(0, 0, signf(w) * clampf(err * pump_gain, -pump_gain, pump_gain)))
