class_name FirstPersonRig
extends Node3D
## First-person view from the runner's eyes, built like a stabilised broadcast head-cam:
##  * eye follows the interpolated body; height eases between standing / sliding
##  * look direction leads into bends (aims at the track a few metres ahead)
##  * stride-synced head bob (vertical twice per stride cycle, lateral once), small and smooth
##  * leans into bends with the centripetal acceleration; landing dip on a spring; lurch on a stumble
##  * wide FOV that opens with speed and with the boost
##  * the runner's own arms pump in view (procedural, in time with the stride), the body itself is
##    hidden from this camera (its shadow still falls on the track)
## Mouse / right stick look around (offsets returned by FollowCamera).

const BODY_LAYER := 1 << 19          ## render layer of the player's own body (hidden here)
const ARMS_LAYER := 1 << 18          ## render layer of the view arms (only this camera)

@export var eye_height := 1.66
@export var slide_eye_height := 0.78
@export var eye_forward := 0.14
@export var fov_add := 14.0          ## wider than the chase camera
@export var speed_fov := 8.0
@export var boost_fov := 6.0
@export var bob_vertical := 0.032
@export var bob_lateral := 0.018
@export var bob_roll := 0.006
@export var bend_lean := 0.16        ## roll per (rad/s of turn * m/s) ... clamped
@export var look_ahead := 7.0        ## m

var target: RunnerBody
var course: RaceCourse
var camera: Camera3D
var motion_scale := 1.0              ## settings: 0 = no bob / lean / lurch
var base_fov := 70.0
var yaw_offset := 0.0
var pitch_offset := 0.0

var _phase := 0.0
var _yaw := 0.0
var _yaw_rate := 0.0
var _roll := 0.0
var _eye_h := 1.66
var _dip := 0.0
var _dip_v := 0.0
var _lurch := 0.0
var _arms: Node3D
var _sh_l: Node3D
var _sh_r: Node3D
var _el_l: Node3D
var _el_r: Node3D
var _arm_pose := Vector3.ZERO        # extra pose blend: x = jump, y = slide, z = stumble


func _ready() -> void:
	top_level = true
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	camera = Camera3D.new()
	camera.near = 0.04
	camera.cull_mask = 0xFFFFF & ~BODY_LAYER
	add_child(camera)


func set_target(t: RunnerBody) -> void:
	if target and target.landed.is_connected(_on_landed):
		target.landed.disconnect(_on_landed)
		target.stumbled.disconnect(_on_stumbled)
	target = t
	if target == null:
		return
	target.landed.connect(_on_landed)
	target.stumbled.connect(_on_stumbled)
	_yaw = atan2(-target.facing.x, -target.facing.z)
	_hide_body.call_deferred()
	if _arms == null:
		_build_arms()


## the player's own model goes on a layer this camera does not draw (other cameras still do)
func _hide_body() -> void:
	if target == null:
		return
	for n in target.find_children("*", "VisualInstance3D", true, false):
		(n as VisualInstance3D).layers = BODY_LAYER


func _on_landed(v: float) -> void:
	_dip_v -= clampf(v, 0.0, 12.0) * 0.05 * motion_scale


func _on_stumbled(s: float) -> void:
	_lurch = maxf(_lurch, (0.08 + 0.12 * s) * motion_scale)


func _process(delta: float) -> void:
	if target == null:
		return
	var xf := target.get_global_transform_interpolated()
	var speed := target.planar_speed
	var grounded := target.is_grounded and target.state == RunnerBody.State.GROUNDED

	# ---- look direction: along the track, aimed a little ahead into the bend
	var dir := target.facing
	if course and course.lane_mode:
		var d0 := course.direction_at(xf.origin)
		if d0 != Vector3.ZERO:
			var d1 := course.direction_at(xf.origin + d0 * look_ahead)
			dir = (d0 + d1 * 0.8).normalized() if d1 != Vector3.ZERO else d0
	var goal_yaw := atan2(-dir.x, -dir.z)
	var prev_yaw := _yaw
	_yaw = lerp_angle(_yaw, goal_yaw, 1.0 - exp(-7.0 * delta))
	_yaw_rate = lerpf(_yaw_rate, angle_difference(prev_yaw, _yaw) / maxf(delta, 1e-4), 1.0 - exp(-4.0 * delta))

	# ---- stride phase (pi per footstep) drives the bob and the arms
	var stride_len := clampf(0.6 + 0.16 * speed, 1.0, 2.4)
	if grounded and speed > 0.5:
		_phase = fmod(_phase + PI * speed * delta / stride_len, TAU * 2.0)
	var run_k := clampf(speed / 9.0, 0.0, 1.3) * (1.0 if grounded else 0.3)
	var m := motion_scale
	var bob_y := (cos(_phase * 2.0) * 0.5 + 0.5) * -bob_vertical * run_k * m
	var bob_x := sin(_phase) * bob_lateral * run_k * m
	var bob_r := sin(_phase) * bob_roll * run_k * m

	# ---- springs: landing dip, stumble lurch, eye height
	_dip_v += (-_dip * 90.0 - _dip_v * 14.0) * delta
	_dip += _dip_v * delta
	_lurch = move_toward(_lurch, 0.0, delta * 0.6)
	var sliding := target.state == RunnerBody.State.SLIDING
	_eye_h = lerpf(_eye_h, slide_eye_height if sliding else eye_height, 1.0 - exp(-12.0 * delta))
	var lean_goal := clampf(-_yaw_rate * speed * bend_lean * 0.1, -0.06, 0.06) * m
	_roll = lerpf(_roll, lean_goal, 1.0 - exp(-3.0 * delta))

	var basis := Basis(Vector3.UP, _yaw + yaw_offset)
	var eye := xf.origin + Vector3.UP * (_eye_h + bob_y + _dip) + basis * Vector3(bob_x, 0.0, -eye_forward)
	global_transform = Transform3D(basis, eye)
	var pitch := pitch_offset - _lurch + (0.06 if sliding else 0.0) - 0.035
	camera.rotation = Vector3(pitch, 0.0, _roll + bob_r)

	# ---- FOV: wide, opens with speed and boost
	var boost_k := clampf(target._speed_bonus / maxf(target.boost_extra_speed, 0.1), 0.0, 1.0)
	var fov_goal := base_fov + fov_add + speed_fov * smoothstep(6.0, 12.0, speed) + boost_fov * boost_k
	camera.fov = lerpf(camera.fov, fov_goal, 1.0 - exp(-3.0 * delta))

	_update_arms(delta, speed, grounded, sliding)


# ------------------------------------------------------------------ arms

func _arms_visible(v: bool) -> void:
	if _arms:
		_arms.visible = v


func _build_arms() -> void:
	_arms = Node3D.new()
	_arms.name = "Arms"
	camera.add_child(_arms)
	var skin := _find_skin_material()
	var band := StandardMaterial3D.new()
	band.albedo_color = target.get_meta(&"color", Color(0.9, 0.3, 0.2))
	band.roughness = 0.8
	var parts_l := _make_arm(skin, band)
	var parts_r := _make_arm(skin, band)
	_sh_l = parts_l[0]
	_el_l = parts_l[1]
	_sh_r = parts_r[0]
	_el_r = parts_r[1]
	_sh_l.position = Vector3(-0.23, -0.27, 0.06)
	_sh_r.position = Vector3(0.23, -0.27, 0.06)
	_arms.add_child(_sh_l)
	_arms.add_child(_sh_r)


func _find_skin_material() -> Material:
	for mi in target.find_children("*", "MeshInstance3D", true, false):
		var mesh := (mi as MeshInstance3D).mesh
		if mesh == null:
			continue
		for i in mesh.get_surface_count():
			var mat := mesh.surface_get_material(i)
			if mat and mat.resource_name.to_lower().contains("skin"):
				return mat
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.76, 0.55, 0.42)
	m.roughness = 0.65
	return m


## shoulder pivot -> upper arm (0.30 m) -> elbow pivot -> forearm (0.27 m) + wristband + hand
func _make_arm(skin: Material, band: Material) -> Array:
	var sh := Node3D.new()
	var upper := _part(CapsuleMesh.new(), 0.042, 0.34, skin)
	upper.position = Vector3(0, -0.15, 0)
	sh.add_child(upper)
	var el := Node3D.new()
	el.position = Vector3(0, -0.3, 0)
	sh.add_child(el)
	var fore := _part(CapsuleMesh.new(), 0.034, 0.3, skin)
	fore.position = Vector3(0, -0.135, 0)
	el.add_child(fore)
	var wb := _part(CylinderMesh.new(), 0.037, 0.05, band)
	wb.position = Vector3(0, -0.22, 0)
	el.add_child(wb)
	var hand := _part(SphereMesh.new(), 0.045, 0.09, skin)
	hand.position = Vector3(0, -0.29, 0)
	hand.scale = Vector3(0.85, 1.0, 1.1)
	el.add_child(hand)
	return [sh, el]


func _part(mesh: PrimitiveMesh, r: float, h: float, mat: Material) -> MeshInstance3D:
	if mesh is CapsuleMesh:
		mesh.radius = r
		mesh.height = h
	elif mesh is CylinderMesh:
		mesh.top_radius = r
		mesh.bottom_radius = r
		mesh.height = h
	elif mesh is SphereMesh:
		mesh.radius = r
		mesh.height = h
	mesh.material = mat
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.layers = ARMS_LAYER
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


func _update_arms(delta: float, speed: float, grounded: bool, sliding: bool) -> void:
	if _arms == null:
		return
	var k := 1.0 - exp(-10.0 * delta)
	var goal := Vector3(0.0 if grounded else 1.0, 1.0 if sliding else 0.0,
			1.0 if target.state == RunnerBody.State.STUMBLING else 0.0)
	_arm_pose = _arm_pose.lerp(goal, k)
	var sprint_k := clampf((speed - 3.0) / 8.0, 0.0, 1.0)
	var amp := deg_to_rad(lerpf(22.0, 46.0, sprint_k))
	var calm := (1.0 - _arm_pose.x * 0.6) * (1.0 - _arm_pose.y)
	for side in [-1.0, 1.0]:
		var sh := _sh_l if side < 0.0 else _sh_r
		var el := _el_l if side < 0.0 else _el_r
		# sprint mechanics: upper arm swings ~+50 deg forward / -40 deg back from the shoulder,
		# elbow held near 90 deg (a little tighter in front, more open behind); the forward
		# swing carries the fist up to about shoulder height and slightly toward the midline
		var sw: float = sin(_phase) * side
		var fwd: float = deg_to_rad(5.0) + sw * amp * calm + _arm_pose.x * deg_to_rad(30.0) \
				- _arm_pose.y * deg_to_rad(35.0) + _arm_pose.z * deg_to_rad(50.0)
		var inward: float = maxf(sw, 0.0) * deg_to_rad(14.0) * calm
		sh.rotation = Vector3(fwd, side * inward, side * (deg_to_rad(7.0) + _arm_pose.y * deg_to_rad(30.0)))
		el.rotation = Vector3(deg_to_rad(88.0) - sw * deg_to_rad(12.0) - _arm_pose.y * 0.5, 0.0, 0.0)
