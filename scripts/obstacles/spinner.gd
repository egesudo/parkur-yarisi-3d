@tool
class_name Spinner
extends Node3D
## Rotating sweeper arm driven by a motor torque.
##
## The arm is a free RigidBody3D that may only rotate about Y (axis locks). Every physics
## step a DC-motor model applies   tau = clamp(k * (w_target - w) * I, +-max_torque)
## so a runner caught by the arm really loads the motor (it slows down, then recovers),
## and the arm transfers real momentum into whatever it hits.
##   kind "low"  -> arm at knee height: jump over it
##   kind "high" -> arm at head height: slide under it

@export_enum("low", "high") var kind := "low":
	set(v):
		kind = v
		if is_inside_tree():
			_build.call_deferred()
@export var angular_speed := 1.3          ## rad/s target (sign = direction)
@export var max_torque := 90000.0         ## N*m motor limit
@export var arm_mass := 350.0

var arm: RigidBody3D
var _base: StaticBody3D


func _ready() -> void:
	_build()


func _build() -> void:
	for c in get_children():
		c.queue_free()
	_base = StaticBody3D.new()
	_base.name = "Base"
	add_child(_base)
	PropBuilder.build(_base, "obstacles/spinner_base", PropBuilder.CollisionMode.BOX)

	arm = RigidBody3D.new()
	arm.name = "Arm"
	arm.mass = arm_mass
	arm.gravity_scale = 0.0
	arm.can_sleep = false
	arm.collision_layer = Layers.OBSTACLE
	arm.collision_mask = Layers.RUNNER | Layers.OBSTACLE
	arm.axis_lock_linear_x = true
	arm.axis_lock_linear_y = true
	arm.axis_lock_linear_z = true
	arm.axis_lock_angular_x = true
	arm.axis_lock_angular_z = true
	arm.angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	arm.angular_damp = 0.0
	var pm := PhysicsMaterial.new()
	pm.friction = 0.4
	pm.bounce = 0.2
	arm.physics_material_override = pm
	add_child(arm)
	PropBuilder.build(arm, "obstacles/spinner_arm_" + kind, PropBuilder.CollisionMode.NONE)

	# explicit compound collision matching the model (hub + arm as capsules)
	var arm_y := 0.5 if kind == "low" else 1.45
	var hub_h := 1.0 if kind == "low" else 1.9
	var hub := CylinderShape3D.new()
	hub.radius = 0.45
	hub.height = hub_h
	_add_shape(arm, hub, Transform3D(Basis(), Vector3(0, 0.3 + hub_h * 0.5, 0)))
	var bar := CapsuleShape3D.new()
	bar.radius = 0.3
	bar.height = 12.6
	_add_shape(arm, bar, Transform3D(Basis(Vector3.FORWARD, PI * 0.5), Vector3(0, arm_y, 0)))
	if not Engine.is_editor_hint():
		arm.angular_velocity = Vector3(0, angular_speed, 0)


func _add_shape(body: Node, shape: Shape3D, xf: Transform3D) -> void:
	var cs := CollisionShape3D.new()
	cs.shape = shape
	cs.transform = xf
	body.add_child(cs)


func _physics_process(_delta: float) -> void:
	if Engine.is_editor_hint() or arm == null:
		return
	# motor: proportional speed controller with a torque limit
	var inertia := 1.0 / maxf(PhysicsServer3D.body_get_direct_state(arm.get_rid()).inverse_inertia.y, 1e-6)
	var w := arm.angular_velocity.y
	var tau := clampf((angular_speed - w) * inertia * 6.0, -max_torque, max_torque)
	arm.apply_torque(Vector3(0, tau, 0))
