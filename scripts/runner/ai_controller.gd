class_name AIController
extends Node
## AI racer. Drives a RunnerBody through the same interface as PlayerController
## (input_move / input_sprint / request_jump / request_slide), so it obeys exactly the
## same physics as the player.
##
## Navigation: follow the course's centre-line waypoints with a personal lane offset.
## Perception: ray casts every physics step
##   low  (0.45 m)  - something to jump over (low spinner arm, crate)
##   mid  (1.0 m)   - blocking obstacle: steer around it (static) or wait (moving: hammer)
##   high (1.55 m)  - something to slide under (high spinner arm)
##   ground ahead   - edge of a gap: jump if there is a landing (moving platform) else wait
##   whiskers +-35° - other runners / rails: steer away
## Skill (0..1) controls reaction reliability and top speed.

@export_range(0.0, 1.0) var skill := 0.8
@export var lane_offset := 0.0
var rng_seed := -1                  ## >= 0: reproducible decisions (tests); set before _ready

var body: RunnerBody
var course: RaceCourse
var _wp_i := 0                      # index of the waypoint we are heading to
var debug_state := ""

var _rng := RandomNumberGenerator.new()
var _query := PhysicsRayQueryParameters3D.new()
var _jump_cd := 0.0
var _slide_cd := 0.0
var _stuck_timer := 0.0
var _stuck_progress := -INF        # metres along the course at the last stuck check
var _stuck_count := 0
var _wait_timer := 0.0
var _commit_timer := 0.0           # after waiting too long: go for it, ignore "wait"
var _saving := false               # recovering stamina (no sprint) until the tank is refilled

const NO_EDGE_TAGS := ["launch", "boost", "ramp_top", "landing"]


func _ready() -> void:
	body = get_parent() as RunnerBody
	if rng_seed >= 0:
		_rng.seed = rng_seed
	else:
		_rng.randomize()
	_query.collision_mask = Layers.WORLD | Layers.OBSTACLE | Layers.RUNNER
	_query.exclude = [body.get_rid()]


func _physics_process(delta: float) -> void:
	if body == null or course == null:
		return
	if not body.controls_enabled:
		return
	_jump_cd -= delta
	_slide_cd -= delta
	var pos := body.global_position
	var wp := _current_waypoint(pos)
	var tag: String = wp.get("tag", "")

	# ---- where do we want to go
	var target: Vector3 = wp.pos
	var node = wp.get("node")
	if node != null and is_instance_valid(node):
		target = (node as Node3D).global_position
	# stay inside the narrower of this and the next piece (look ahead at track narrowing)
	var width := minf(float(wp.get("width", 10.0)), float(_next_waypoint(wp).get("width", 10.0)))
	var half := maxf(width * 0.5 - 0.8, 0.0)
	var path_dir := _path_dir(_wp_i)
	target += Vector3(path_dir.z, 0.0, -path_dir.x) * clampf(lane_offset, -half, half)   # + = runner's left
	var to := target - pos
	to.y = 0.0
	var dir := to.normalized() if to.length() > 0.2 else Vector3.BACK
	var lat := Vector3(dir.z, 0.0, -dir.x)

	var speed := body.planar_speed
	var sprint := true
	var want_jump := false
	var want_slide := false
	var wait := false
	var avoid := 0.0
	debug_state = "run"

	var tagged := {}
	if body.is_grounded and body.state != RunnerBody.State.STUMBLING:
		tagged = _tagged_obstacle(pos, dir, clampf(2.5 + speed * 0.6, 4.0, 9.0))
	if not tagged.is_empty():
		# race obstacles say what they need (meta "ai_action"): time the jump / slide to them
		var d: float = tagged.dist
		if tagged.action == &"jump":
			debug_state = "jump %s" % tagged.kind
			if d < 0.42 * speed + 0.6 and d > 0.9:
				want_jump = true
		elif tagged.action == &"slide":
			debug_state = "slide under %s" % tagged.kind
			if d < 1.0 + 0.16 * speed and speed > body.slide_min_speed + 0.3:
				want_slide = true
	elif body.is_grounded and body.state != RunnerBody.State.STUMBLING:
		# ---- obstacle rays
		var look := clampf(2.2 + speed * 0.3, 2.5, 5.5)
		var low := _ray_dir(pos, 0.45, dir, look)
		var mid := _ray_dir(pos, 1.0, dir, look)
		var high := _ray_dir(pos, 1.55, dir, look)
		var low_hit := _is_obstacle(low)
		var mid_hit := _is_obstacle(mid)
		var high_hit := _is_obstacle(high)
		if mid_hit:
			var d := pos.distance_to(mid.position)
			if _is_moving(mid.collider):
				wait = d < 4.0
				debug_state = "wait (moving obstacle)"
			else:
				avoid = _free_side(pos, dir, lat)
				debug_state = "steer around"
		elif low_hit:
			var d := pos.distance_to(low.position)
			if d < 1.4 + speed * 0.14:
				want_jump = true
				debug_state = "jump obstacle"
		elif high_hit:
			var d := pos.distance_to(high.position)
			if speed > body.slide_min_speed + 0.3 and d < 2.0 + speed * 0.12:
				want_slide = true
				debug_state = "slide under"

		# ---- gaps (moving platforms)
		if not tag in NO_EDGE_TAGS:
			var near_edge := not _has_ground(pos + dir * 0.9)
			var far_edge := not _has_ground(pos + dir * (1.0 + speed * 0.3))
			if far_edge or near_edge:
				sprint = false
				var landing := _has_ground(pos + dir * (1.0 + speed * 0.3 + 2.2))
				if landing:
					if near_edge:
						want_jump = true
						debug_state = "jump gap"
				else:
					wait = true
					debug_state = "wait at edge"

		# ---- whiskers: runners and walls beside the path
		for s: float in [-1.0, 1.0]:
			var wdir := (dir + lat * s * 0.7).normalized()
			var w := _ray_dir(pos, 0.9, wdir, 2.2)
			if not w.is_empty():
				avoid -= s * (1.2 - pos.distance_to(w.position) / 2.2)

	if tag == "platform" or tag == "pendulums":
		sprint = false

	# ---- skill: imperfect reactions (the action is taken a little later)
	var reliability := lerpf(0.25, 1.0, skill)
	if want_jump and _jump_cd <= 0.0 and _rng.randf() < reliability:
		body.request_jump()
		_jump_cd = 0.45
	if want_slide and _slide_cd <= 0.0 and _rng.randf() < reliability:
		body.request_slide()
		_slide_cd = 1.0

	# ---- output
	var move := (dir + lat * clampf(avoid, -1.5, 1.5)).normalized()
	_commit_timer -= delta
	if wait and _commit_timer <= 0.0:
		_wait_timer += delta
		move = Vector3.ZERO
		if _wait_timer > 4.0:          # never wait forever: commit for a moment
			_wait_timer = 0.0
			_commit_timer = 1.5
	else:
		wait = false
		_wait_timer = 0.0
	body.input_move = move
	body.input_sprint = sprint and skill > 0.3 and _want_sprint(pos)
	_maybe_boost(pos)
	body.input_jump_held = true
	_check_stuck(delta, pos, wait)


## Stamina plan: sprint while the tank lasts, then run at pace until it is refilled (better
## athletes refill less before going again); everything left goes into the final kick.
func _want_sprint(pos: Vector3) -> bool:
	if body.winded:
		return false
	var remaining := course.length() * (1.0 - course.progress_of(pos))
	if remaining < lerpf(55.0, 110.0, skill):
		return true
	if body.stamina < 0.15:
		_saving = true
	elif body.stamina > lerpf(0.8, 0.5, skill):
		_saving = false
	return not _saving


func _maybe_boost(pos: Vector3) -> void:
	if body.boost_charges() < 1 or not body.is_grounded or body.state != RunnerBody.State.GROUNDED:
		return
	var remaining := course.length() * (1.0 - course.progress_of(pos))
	var kick := remaining < lerpf(40.0, 90.0, skill)
	if (kick or body.boost_meter > 0.99) and body.planar_speed > body.run_speed - 0.5 and _rng.randf() < 0.05:
		body.use_boost()


func _wp_pos(i: int) -> Vector3:
	var wp: Dictionary = course.waypoints[clampi(i, 0, course.waypoints.size() - 1)]
	var node = wp.get("node")
	if node != null and is_instance_valid(node):
		return (node as Node3D).global_position
	return wp.pos


## anchor of waypoint i: where it was placed, ignoring the motion of a moving node
## (a moving platform swings sideways; the path itself does not)
func _wp_anchor(i: int) -> Vector3:
	return course.waypoints[clampi(i, 0, course.waypoints.size() - 1)].pos


## direction of the path arriving at waypoint i (flat, from the anchors)
func _path_dir(i: int) -> Vector3:
	var n := course.waypoints.size()
	if n < 2:
		return Vector3.BACK
	var a := _wp_anchor(i - 1 if i > 0 else 0)
	var b := _wp_anchor(i if i > 0 else 1)
	var d := b - a
	d.y = 0.0
	return d.normalized() if d.length() > 0.01 else Vector3.BACK


func _current_waypoint(pos: Vector3) -> Dictionary:
	# the target is the first waypoint still clearly ahead of us along the path; works for any
	# path shape (straight course, oval), and steps back after a respawn to an earlier point
	var n := course.waypoints.size()
	# (judged on the anchors: "have I passed it" must not flicker as a platform moves)
	while _wp_i > 0 and (_wp_anchor(_wp_i - 1) - pos).dot(_path_dir(_wp_i - 1)) > 1.5:
		_wp_i -= 1
	while _wp_i < n and (_wp_anchor(_wp_i) - pos).dot(_path_dir(_wp_i)) <= 1.5:
		_wp_i += 1
	if _wp_i < n:
		return course.waypoints[_wp_i]
	return {"pos": pos + body.facing * 20.0, "width": 10.0, "tag": "end"}


func _next_waypoint(wp: Dictionary) -> Dictionary:
	var i := course.waypoints.find(wp)
	return course.waypoints[i + 1] if i >= 0 and i + 1 < course.waypoints.size() else wp


## nearest obstacle ahead that carries an "ai_action" meta: {action, kind, dist} or {}
func _tagged_obstacle(pos: Vector3, dir: Vector3, look: float) -> Dictionary:
	var best := {}
	# 0.8 and 0.88 both: the hurdle bar (0.77-0.84) and the steeple beam (0.79-0.91) are thin
	for h: float in [0.2, 0.8, 0.88, 1.3]:
		var hit := _ray_dir(pos, h, dir, look)
		if hit.is_empty() or not (hit.collider as Object).has_meta(&"ai_action"):
			continue
		var d := pos.distance_to(Vector3(hit.position.x, pos.y, hit.position.z))
		if best.is_empty() or d < best.dist:
			best = {"action": hit.collider.get_meta(&"ai_action"), "kind": hit.collider.get_meta(&"obstacle", &""), "dist": d}
	return best


func _ray_dir(pos: Vector3, height: float, dir: Vector3, dist: float) -> Dictionary:
	var from := pos + Vector3(0, height, 0)
	_query.from = from
	_query.to = from + dir * dist
	return body.get_world_3d().direct_space_state.intersect_ray(_query)


func _has_ground(p: Vector3) -> bool:
	_query.from = p + Vector3(0, 1.0, 0)
	_query.to = p + Vector3(0, -2.5, 0)
	var hit := body.get_world_3d().direct_space_state.intersect_ray(_query)
	return not hit.is_empty() and not _is_runner(hit.collider)


func _free_side(pos: Vector3, dir: Vector3, lat: Vector3) -> float:
	var left := _ray_dir(pos, 1.0, (dir + lat).normalized(), 4.0)
	var right := _ray_dir(pos, 1.0, (dir - lat).normalized(), 4.0)
	var dl := 4.0 if left.is_empty() else pos.distance_to(left.position)
	var dr := 4.0 if right.is_empty() else pos.distance_to(right.position)
	return 1.4 if dl >= dr else -1.4


## A ray hit that blocks us: not another runner, and not a walkable slope (ramps).
func _is_obstacle(hit: Dictionary) -> bool:
	return not hit.is_empty() and not _is_runner(hit.collider) and (hit.normal as Vector3).y < 0.6


func _is_runner(o: Object) -> bool:
	return o is RunnerBody


func _is_moving(o: Object) -> bool:
	return o is RigidBody3D and (o as RigidBody3D).linear_velocity.length() > 1.2


func _check_stuck(delta: float, pos: Vector3, waiting: bool) -> void:
	_stuck_timer += delta
	if _stuck_timer < (10.0 if waiting else 2.5):
		return
	_stuck_timer = 0.0
	var progress_m := course.progress_of(pos) * course.length()
	if progress_m - _stuck_progress < 1.0:
		_stuck_count += 1
		body.request_jump()
		lane_offset = -lane_offset if absf(lane_offset) > 0.5 else _rng.randf_range(-3.0, 3.0)
		if _stuck_count >= 3:
			body.respawn()
			_stuck_count = 0
	else:
		_stuck_count = 0
	_stuck_progress = progress_m
