class_name LaneRunController
extends Node
## Player control on a lane course (stadium): the athlete runs on by itself along the track;
## A / D pick the lane to the left / right. Nothing is teleported: the controller only tilts
## the direction the legs push in (RunnerBody.input_move), so the sideways move is a real
## acceleration limited by ground friction, and a runner already in that lane blocks you
## physically (you bump shoulders, you do not pass through).
##
##   A / D       lane left (inside) / right (outside)
##   W / S       normal pace / ease off (recovers stamina faster)
##   Shift       sprint (drains stamina)      Space  jump      Ctrl  slide
##   E           fire one boost charge         R      respawn at the last checkpoint

signal lane_changed(target_lane: int)

@export var lane_change_speed := 3.2      ## m/s sideways at most (one lane in ~0.45 s)
@export var lane_gain := 3.0              ## 1/s, sideways speed per metre of lane error
@export var ease_off_input := 0.72        ## input length when easing off (fraction of run speed)

var body: RunnerBody
var course: RaceCourse
var camera: Node3D                        ## unused here, kept for the PlayerController API
var target_lane := 0


func _ready() -> void:
	body = get_parent() as RunnerBody


func _physics_process(_delta: float) -> void:
	if body == null or course == null:
		return
	var pos := body.global_position
	if target_lane == 0:
		target_lane = course.lane_of(pos)
	var n := course.lane_count_total()
	if body.controls_enabled:
		# keys: one press = one lane. Stick: a radial flick (> 0.55, mostly sideways) = one lane,
		# re-armed once the stick is back near the centre, so a forward push never changes lane
		var step := 0
		if _key_pressed("move_left"):
			step -= 1
		if _key_pressed("move_right"):
			step += 1
		var stick := Vector2(Input.get_joy_axis(0, JOY_AXIS_LEFT_X), Input.get_joy_axis(0, JOY_AXIS_LEFT_Y))
		if stick.length() < 0.3:
			_stick_armed = true
		elif _stick_armed and stick.length() > 0.55 and absf(stick.x) > absf(stick.y) * 1.2:
			_stick_armed = false
			step += signi(int(signf(stick.x)))
		if step != 0:
			_set_lane(target_lane + step, n)
	var fwd := ease_off_input if Input.is_action_pressed("move_back") else 1.0
	body.input_move = lane_input(body, course as StadiumTrack, target_lane, fwd, lane_gain, lane_change_speed)
	body.input_sprint = Input.is_action_pressed("sprint")
	if course is StadiumTrack:
		body.hurdle_eta = hurdle_eta(body, course as StadiumTrack)
	body.input_jump_held = Input.is_action_pressed("jump")
	if Input.is_action_just_pressed("jump"):
		body.request_jump()
	if Input.is_action_just_pressed("slide"):
		body.request_slide()
	if Input.is_action_just_pressed("boost"):
		body.use_boost()
	if Input.is_action_just_pressed("respawn"):
		body.respawn()


## Seconds until `r`'s ideal take-off (top of the flight over the bar) for the next hurdle or
## steeple barrier in its path, INF if none within 25 m. Shared with the AI.
static func hurdle_eta(r: RunnerBody, track: StadiumTrack) -> float:
	var obs := track.obstacles
	if obs == null:
		return INF
	var sd := track.project(r.global_position)
	var v := maxf(r.planar_speed, 1.0)
	for e: Dictionary in obs.entries:
		var ahead: float = e.s - sd.x
		if ahead < 0.0:
			continue
		if ahead > 25.0:
			break
		if (e.kind != &"hurdle" and e.kind != &"barrier") or sd.y < e.d0 - 0.35 or sd.y > e.d1 + 0.35:
			continue
		r.next_barrier_height = SteepleBarrier.HEIGHT if e.kind == &"barrier" else TrackHurdle.BAR_HEIGHT
		return (ahead - 0.1 - (v * r.jump_apex_time() + 0.25)) / v
	return INF


## Direction the legs should push to run along the track in `lane` (shared with the AI):
## along the track plus a sideways component proportional to the distance to the lane centre,
## both as fractions of the runner's target speed.
static func lane_input(r: RunnerBody, track: StadiumTrack, lane: int, fwd := 1.0, gain := 3.0, max_lat := 3.2) -> Vector3:
	var sd := track.project(r.global_position)
	var err := track.lane_centre(lane) - sd.y          # + = the lane is further out
	var lat := clampf(err * gain, -max_lat, max_lat)
	var v := maxf(r.target_speed(), 0.1)
	return (track.tangent(sd.x) * fwd + track.outward(sd.x) * (lat / v)).limit_length(1.0)


var _stick_armed := true


## just pressed on a key / button (the stick axis is handled radially above)
func _key_pressed(action: StringName) -> bool:
	return Input.is_action_just_pressed(action) and absf(Input.get_joy_axis(0, JOY_AXIS_LEFT_X)) < 0.2


func _set_lane(lane: int, n: int) -> void:
	lane = clampi(lane, 1, n)
	if lane != target_lane:
		target_lane = lane
		lane_changed.emit(lane)
