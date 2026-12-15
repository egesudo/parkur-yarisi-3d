class_name MedicineBall
extends RigidBody3D
## 7 kg training ball (1:10 of a 70 kg runner, so Jolt resolves their contacts stably),
## r = 0.2 m, rolling across the lanes. A real rigid body: it rolls
## (friction turns sliding into rolling), loses speed to rolling resistance (a soft rubber
## ball sinking into a rubber track: a constant drag, so a gentle roll comes to rest), bounces off
## hurdles and runners. A ball meeting a runner's feet trips the runner (RunnerBody.trip),
## harder the faster it comes in; a runner in the air above it is not tripped.
## A ball that has come to rest is collected (it shrinks away) after SETTLE_TIME.

const RADIUS := 0.2
const SETTLE_TIME := 1.2
const C_RR := 0.09          ## rolling-resistance coefficient: with spin losses ~0.9 m/s^2

var age := 0.0
var max_age := 9.0
var _hit := {}              # RunnerBody -> true
var _prev_v := Vector3.ZERO # velocity before this step's contacts (body_entered comes after them)
var _still := 0.0
var _leaving := false


func _init() -> void:
	mass = 7.0
	collision_layer = Layers.OBSTACLE
	collision_mask = Layers.OBSTACLE_MASK
	contact_monitor = true
	max_contacts_reported = 4
	continuous_cd = true
	angular_damp = 0.1            # air / spin losses; the rolling resistance is a force (below)
	var pm := PhysicsMaterial.new()
	pm.friction = 0.8
	pm.bounce = 0.35
	physics_material_override = pm
	set_meta(&"ai_action", &"jump")
	set_meta(&"obstacle", &"ball")


func _ready() -> void:
	add_to_group(&"medicine_ball")
	var cs := CollisionShape3D.new()
	var sp := SphereShape3D.new()
	sp.radius = RADIUS
	cs.shape = sp
	add_child(cs)
	add_child(AssetLibrary.instantiate("stadium/medicine_ball"))
	VisRange.apply(self, VisRange.SMALL, false)
	body_entered.connect(_on_body_entered)


func _physics_process(delta: float) -> void:
	_prev_v = linear_velocity
	var hv := Vector3(linear_velocity.x, 0.0, linear_velocity.z)
	if get_contact_count() > 0 and absf(linear_velocity.y) < 0.5 and hv.length() > 0.02:
		var f := C_RR * mass * 9.81
		apply_central_force(-hv.normalized() * minf(f, hv.length() * mass / delta * 0.5))
	age += delta
	if age > max_age:
		queue_free()
	_still = _still + delta if linear_velocity.length() < 0.25 and age > 0.5 else 0.0
	if _still > SETTLE_TIME and not _leaving:
		_leaving = true
		collision_layer = 0
		freeze = true
		var tw := create_tween()
		tw.tween_property(get_child(-1), "scale", Vector3.ONE * 0.05, 0.3)
		tw.tween_callback(queue_free)


func _on_body_entered(body: Node) -> void:
	var r := body as RunnerBody
	if r == null or _hit.has(r):
		return
	_hit[r] = true
	var feet_above := r.global_position.y - (global_position.y + RADIUS)
	if feet_above > -0.05:
		return                   # landed on / jumped over it
	var rel := (_prev_v - r.linear_velocity)
	rel.y = 0.0
	if rel.length() > 1.5:
		r.trip(clampf(rel.length() / 10.0, 0.25, 0.7))
