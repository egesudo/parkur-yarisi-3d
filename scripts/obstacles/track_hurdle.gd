class_name TrackHurdle
extends RigidBody3D
## Athletics hurdle as a real rigid body (Jolt): 10 kg, L-shaped feet pointing at the runner
## with the counterweight low in the feet, so it stands on its own and tips over forward when
## pushed at the bar, like a regulation hurdle (topples at roughly 30 N·m about the base,
## i.e. ~36 N at the 0.84 m bar).
##
## Local frame: +Z = running direction, the feet point to -Z (approach side), origin = the
## ground under the bar's centre.
##
## A runner whose legs meet the bar (feet below the bar when touching) trips: RunnerBody.trip().
## A runner that touches it in any way does not get the clean-pass reward (TrackObstacles).

const BAR_HEIGHT := 0.84
const WIDTH := 1.18

var height := BAR_HEIGHT      ## bar height (set before adding): 0.84 sprint hurdles, 0.914 400 m
var batched := false          ## drawn by a HurdleBatch (set before adding), no model of its own

var _touched := {}            # RunnerBody -> true


func _init() -> void:
	mass = 10.0
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = Vector3(0, 0.10, -0.32)        # the counterweights sit in the feet
	collision_layer = Layers.OBSTACLE
	collision_mask = Layers.OBSTACLE_MASK
	contact_monitor = true
	max_contacts_reported = 4
	can_sleep = true
	var pm := PhysicsMaterial.new()
	pm.friction = 0.6
	pm.bounce = 0.05
	physics_material_override = pm
	set_meta(&"ai_action", &"jump")
	set_meta(&"obstacle", &"hurdle")


func _ready() -> void:
	var k := height / BAR_HEIGHT
	_shape(Vector3(WIDTH, 0.07, 0.025), Vector3(0, height - 0.035, 0.01))   # top board
	for sx in [-1.0, 1.0]:
		_shape(Vector3(0.035, 0.80 * k, 0.035), Vector3(sx * 0.58, 0.42 * k, 0))   # upright
		_shape(Vector3(0.04, 0.04, 0.70), Vector3(sx * 0.58, 0.02, -0.33))   # foot
	if not batched:
		var vis := AssetLibrary.instantiate("stadium/hurdle")
		if vis is Node3D:
			(vis as Node3D).scale.y = k
		add_child(vis)
		VisRange.apply(self, VisRange.OBSTACLE)
	body_entered.connect(_on_body_entered)
	sleeping = true


func _shape(size: Vector3, pos: Vector3) -> void:
	var cs := CollisionShape3D.new()
	var b := BoxShape3D.new()
	b.size = size
	cs.shape = b
	cs.position = pos
	add_child(cs)


func is_upright() -> bool:
	return global_basis.y.y > 0.8


func touched_by(r: RunnerBody) -> bool:
	return _touched.has(r)


func _on_body_entered(body: Node) -> void:
	var r := body as RunnerBody
	if r == null or _touched.has(r):
		return
	_touched[r] = true
	if not is_upright():
		return
	var sfx := get_node_or_null(^"/root/Sfx")
	if sfx:
		sfx.play(&"hurdle", global_position + global_basis.y * height, -4.0, randf_range(0.92, 1.08))
	# legs into the bar: the feet were below the bar's top when the body touched it
	var feet_below := height - (r.global_position.y + r.leg_tuck - global_position.y)
	if feet_below > 0.12:
		var rel := r.linear_velocity - linear_velocity
		rel.y = 0.0
		r.trip(clampf(rel.length() / 12.0, 0.25, 0.8))
		# the swinging leg (~12 kg at the speed of the stride) strikes the bar: that blow is
		# what knocks a hurdle down. Delivered at the bar, along the runner's motion.
		var blow := rel.normalized() * clampf(rel.length() * 2.4, 8.0, 26.0)
		sleeping = false
		apply_impulse(blow, global_basis.y * height)
