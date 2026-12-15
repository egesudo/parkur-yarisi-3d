class_name FollowCamera
extends Node3D
## Third-person chase camera.
##  * smooth follow (frame-rate independent exponential smoothing)
##  * mouse / right-stick orbit, SpringArm3D keeps it out of walls
##  * FOV widens with speed
##  * trauma-based camera shake on impacts (Perlin-style noise, amplitude = trauma^2)
##  * track mode (lane races): the yaw follows the course direction; mouse looks around and
##    the view drifts back behind the runner a moment after you let go
##  * first-person mode (C / right stick click): FirstPersonRig, the head-cam with arms. The same
##    look input, shake and settings drive it; the choice is saved.

@export var target_path: NodePath
@export var height_offset := 1.5
@export var distance := 5.5
@export var follow_sharpness := 10.0
@export var mouse_sensitivity := 0.0025
@export var stick_sensitivity := 2.5
@export var min_pitch := -60.0
@export var max_pitch := 25.0
@export var base_fov := 70.0
@export var max_fov := 88.0
@export var fov_speed_min := 6.0
@export var fov_speed_max := 13.0
@export var shake_max_offset := 0.35
@export var shake_max_roll := 0.06
@export var trauma_decay := 1.6

@export var track_return_delay := 0.8      ## s after the last mouse move before the view recentres
@export var track_turn_sharpness := 5.0

var target: RunnerBody
var trauma := 0.0
var course: RaceCourse                     ## set by the RaceManager
var track_follow := false

enum Mode { CHASE, FIRST_PERSON }
var mode := Mode.CHASE
var fp: FirstPersonRig
var _fp_pitch := 0.0

var _yaw_offset := 0.0
var _look_idle := 0.0

var _yaw := 0.0
var _pitch := deg_to_rad(-12.0)
var _noise := FastNoiseLite.new()
var _t := 0.0

@onready var _pitch_node: Node3D = $Pitch
@onready var _arm: SpringArm3D = $Pitch/SpringArm3D
@onready var camera: Camera3D = $Pitch/SpringArm3D/Camera3D


func _ready() -> void:
	top_level = true
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF   # moved every frame in _process
	_noise.noise_type = FastNoiseLite.TYPE_PERLIN
	_noise.frequency = 2.0
	_arm.spring_length = distance
	camera.fov = base_fov
	fp = FirstPersonRig.new()
	fp.name = "FirstPerson"
	add_child(fp)
	if not target_path.is_empty():
		set_target(get_node(target_path))
	# a browser grants pointer lock only inside a click, so there the first click captures
	if DisplayServer.get_name() != "headless" and not OS.has_feature("web"):
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func set_target(t: RunnerBody) -> void:
	if target and target.impacted.is_connected(_on_impacted):
		target.impacted.disconnect(_on_impacted)
	target = t
	if target == null:
		return
	target.impacted.connect(_on_impacted)
	_arm.add_excluded_object(target.get_rid())
	global_position = target.global_position + Vector3.UP * height_offset
	fp.course = course
	fp.set_target(target)


## The camera to show while racing (the flyover lands on it).
func active_camera() -> Camera3D:
	return fp.camera if mode == Mode.FIRST_PERSON else camera


## Switches between the chase view and the head-cam. `make_current` is false while another
## camera (flyover, podium, broadcast shot) is on air: the choice then applies when it hands back.
func set_mode(m: Mode, make_current := true) -> void:
	mode = m
	if make_current:
		active_camera().make_current()


## Broadcast-style finish shot: a long-lens camera on a dolly beside the home straight runs
## level with the player for a few seconds, then hands back (chase view: the race is over for them).
var _tv: Camera3D
var _tv_left := 0.0
var _tv_s := 0.0


func broadcast_finish(duration := 3.4) -> void:
	var track := course as StadiumTrack
	if track == null or target == null:
		return
	if _tv == null:
		_tv = Camera3D.new()
		_tv.fov = 38.0
		add_child(_tv)
	_tv_s = track.project(target.global_position).x + 6.0
	_tv_left = duration
	_update_tv(0.0)
	_tv.make_current()


func _update_tv(delta: float) -> void:
	var track := course as StadiumTrack
	var tp := target.get_global_transform_interpolated().origin
	var s := track.project(tp).x
	_tv_s += wrapf(s + 2.0 - _tv_s, -200.0, 200.0) * (1.0 - exp(-1.6 * delta))
	var eye := track.point(_tv_s, -6.0) + Vector3.UP * 1.3
	_tv.global_transform = Transform3D(Basis.IDENTITY, eye).looking_at(tp + Vector3.UP * 1.1, Vector3.UP)
	_tv_left -= delta
	if _tv_left <= 0.0 and get_viewport().get_camera_3d() == _tv:
		set_mode(Mode.CHASE)


## True while one of this rig's cameras is the one on screen.
func is_on_air() -> bool:
	var cur := get_viewport().get_camera_3d()
	return cur == camera or cur == fp.camera
	_yaw = atan2(-target.facing.x, -target.facing.z)   # camera -Z looks along facing
	if track_follow:
		_pitch = deg_to_rad(-11.0)


func _setting(key: String, fallback: float) -> float:
	var s := get_node_or_null(^"/root/Settings")
	return s.get_value(key) if s else fallback


func add_trauma(amount: float) -> void:
	trauma = clampf(trauma + amount, 0.0, 1.0)


func _on_impacted(strength: float, _dir: Vector3) -> void:
	# small knocks 0.15, a hard stumble ~0.5: shake = trauma^2, so this stays gentle
	add_trauma((0.12 + strength * 0.4) * _setting("shake", 1.0))


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("camera_toggle") and target and is_on_air():
		set_mode(Mode.CHASE if mode == Mode.FIRST_PERSON else Mode.FIRST_PERSON)
		var s := get_node_or_null(^"/root/Settings")
		if s:
			s.set_value("first_person", 1.0 if mode == Mode.FIRST_PERSON else 0.0)
		return
	var sens := mouse_sensitivity * _setting("mouse", 1.0)
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED and mode == Mode.FIRST_PERSON:
		_yaw_offset = clampf(_yaw_offset - event.relative.x * sens, -1.5, 1.5)
		_fp_pitch = clampf(_fp_pitch - event.relative.y * sens, -0.7, 0.6)
		_look_idle = 0.0
	elif event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		if track_follow:
			_yaw_offset = clampf(_yaw_offset - event.relative.x * sens, -2.6, 2.6)
			_look_idle = 0.0
		else:
			_yaw -= event.relative.x * sens
		_pitch -= event.relative.y * sens
	elif event is InputEventMouseButton and event.pressed:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


## Rivals that come right up to the lens (an 8-lane field runs shoulder to shoulder) fade out
## instead of filling the screen. Meshes are looked up once per runner.
const FADE_NEAR := 0.6                      ## m: fully faded (85 %) at this distance
const FADE_FAR := 1.25                      ## m: no fade beyond this (a rival a stride ahead stays solid)
var _fade_meshes := {}                      # runner -> [GeometryInstance3D]
var _fade_value := {}                       # runner -> last transparency written


func _fade_rivals() -> void:
	var mgr := get_tree().get_first_node_in_group(&"race_manager") as RaceManager
	if mgr == null:
		return
	var cam_pos := active_camera().global_position
	for r in mgr.runners:
		if r == target or not is_instance_valid(r):
			continue
		var d := cam_pos.distance_to(r.global_position + Vector3.UP * 1.1)
		var t := clampf((FADE_FAR - d) / (FADE_FAR - FADE_NEAR), 0.0, 1.0) * 0.85
		if absf(t - _fade_value.get(r, 0.0)) < 0.02:
			continue
		_fade_value[r] = t
		if not _fade_meshes.has(r):
			var vis := r.get_node_or_null(^"Visual")
			_fade_meshes[r] = vis.find_children("*", "GeometryInstance3D", true, false) if vis else []
		for m in _fade_meshes[r]:
			(m as GeometryInstance3D).transparency = t


func _process(delta: float) -> void:
	if target == null:
		return
	_fade_rivals()
	base_fov = _setting("fov", 70.0)
	if _tv and _tv_left > 0.0:
		_update_tv(delta)
	# right stick orbit (radial dead zone, rescaled past it)
	var stick := Vector2(Input.get_joy_axis(0, JOY_AXIS_RIGHT_X), Input.get_joy_axis(0, JOY_AXIS_RIGHT_Y))
	if stick.length() > 0.2:
		stick = stick.normalized() * inverse_lerp(0.2, 1.0, minf(stick.length(), 1.0))
		if mode == Mode.FIRST_PERSON:
			_yaw_offset = clampf(_yaw_offset - stick.x * stick_sensitivity * delta, -1.5, 1.5)
			_fp_pitch = clampf(_fp_pitch - stick.y * stick_sensitivity * delta, -0.7, 0.6)
			_look_idle = 0.0
		else:
			_yaw -= stick.x * stick_sensitivity * delta
			_pitch -= stick.y * stick_sensitivity * delta
	if mode == Mode.FIRST_PERSON:
		_look_idle += delta
		if _look_idle > track_return_delay:
			_yaw_offset = lerpf(_yaw_offset, 0.0, 1.0 - exp(-3.0 * delta))
			_fp_pitch = lerpf(_fp_pitch, 0.0, 1.0 - exp(-3.0 * delta))
		fp.yaw_offset = _yaw_offset
		fp.pitch_offset = _fp_pitch
	fp.motion_scale = _setting("shake", 1.0)
	fp.base_fov = base_fov
	fp._arms_visible(get_viewport().get_camera_3d() == fp.camera)
	_pitch = clampf(_pitch, deg_to_rad(min_pitch), deg_to_rad(max_pitch))
	if track_follow and course:
		var d := course.direction_at(target.global_position)
		if d != Vector3.ZERO:
			_look_idle += delta
			if _look_idle > track_return_delay:
				_yaw_offset = lerpf(_yaw_offset, 0.0, 1.0 - exp(-2.5 * delta))
			var goal_yaw := atan2(-d.x, -d.z) + _yaw_offset
			_yaw = lerp_angle(_yaw, goal_yaw, 1.0 - exp(-track_turn_sharpness * delta))

	# smooth follow of the target's (interpolated) position
	var goal := target.get_global_transform_interpolated().origin + Vector3.UP * height_offset
	global_position = global_position.lerp(goal, 1.0 - exp(-follow_sharpness * delta))
	rotation = Vector3(0.0, _yaw, 0.0)
	_pitch_node.rotation = Vector3(_pitch, 0.0, 0.0)

	# speed -> FOV
	var speed := target.planar_speed
	var k := smoothstep(fov_speed_min, fov_speed_max, speed)
	camera.fov = lerpf(camera.fov, lerpf(base_fov, max_fov, k), 1.0 - exp(-4.0 * delta))

	# shake
	_t += delta
	trauma = maxf(trauma - trauma_decay * delta, 0.0)
	var amp := trauma * trauma
	camera.h_offset = _noise.get_noise_2d(_t * 25.0, 0.0) * shake_max_offset * amp
	camera.v_offset = _noise.get_noise_2d(0.0, _t * 25.0) * shake_max_offset * amp
	camera.rotation.z = _noise.get_noise_2d(_t * 25.0, 100.0) * shake_max_roll * amp
	fp.camera.h_offset = camera.h_offset * 0.25           # head-cam: same shake, much smaller
	fp.camera.v_offset = camera.v_offset * 0.25
