class_name LaneRacerAI
extends AIController
## AI for lane races (stadium). Drives the runner exactly like the player's LaneRunController
## does (same lane steering, same jump / slide / sprint / boost requests), so it obeys the same
## physics and the same rules. What it adds is the decisions:
##
## Lane choice (re-evaluated a few times a second, every lane scored in metres-equivalent):
##   bend distance  the bend ahead is shorter on the inside: (d_lane - d_1) / R per bend metre
##   traffic        a slower runner ahead in the lane holds you up; a runner alongside cannot be
##                  cut through; a runner 1-4 m ahead at the same pace is a slipstream (bonus)
##   obstacles      hurdles: boost for a clean jump vs. the risk of hitting it (skill, fatigue);
##                  banners: a slide costs a little speed
##   change cost    every lane change costs a little; hysteresis + a minimum time between changes
## No lane changes in the last metres before an obstacle (it would spoil the take-off).
##
## Execution errors grow as skill drops: each obstacle gets a planned take-off error
## (normal, sigma 0.12..0.9 m) and a small chance of not reacting at all.
##
## Styles: front (goes early, hugs the inside), draft (sits in slipstreams, late kick),
## careful (avoids hurdles through the open lanes, saves stamina), balanced.

@export var style := &"balanced"

const STYLES := {
	&"front": {"inner": 1.25, "draft": 0.15, "hurdle_gain": 0.7, "resume": 0.45, "kick": 130.0, "balls": 0.8},
	&"draft": {"inner": 1.0, "draft": 0.9, "hurdle_gain": 0.4, "resume": 0.7, "kick": 95.0, "balls": 1.0},
	&"careful": {"inner": 0.9, "draft": 0.4, "hurdle_gain": -0.5, "resume": 0.8, "kick": 70.0, "balls": 1.35},
	&"balanced": {"inner": 1.0, "draft": 0.45, "hurdle_gain": 0.35, "resume": 0.6, "kick": 100.0, "balls": 1.0},
}
const LOOK_DECIDE := 35.0          ## m of obstacles considered for the lane choice
const NO_CHANGE_ZONE := 7.0        ## m before an obstacle in which the lane is kept

var track: StadiumTrack
var target_lane := 0
var lane_changes := 0
var obstacle_errors := 0           ## planned late / early take-offs or missed reactions
var _p: Dictionary
var _eval := 0.0
var _since_change := 10.0
var _plans := {}                   # obstacle entry index -> {offset, miss}


func _ready() -> void:
	super._ready()
	track = course as StadiumTrack
	_p = STYLES.get(style, STYLES[&"balanced"])
	body.respawned.connect(func(): target_lane = 0)


func _physics_process(delta: float) -> void:
	if body == null or track == null or not body.controls_enabled:
		return
	_jump_cd -= delta
	_slide_cd -= delta
	var pos := body.global_position
	var sd := track.project(pos)
	if target_lane == 0:
		target_lane = track.lane_of(pos)
	_since_change += delta
	_eval -= delta
	if _eval <= 0.0:
		_eval = lerpf(0.45, 0.2, skill) * _rng.randf_range(0.8, 1.2)
		_choose_lane(sd)
	body.input_move = LaneRunController.lane_input(body, track, target_lane)
	debug_state = "lane %d" % target_lane
	if body.is_grounded and body.state == RunnerBody.State.GROUNDED:
		_obstacle_actions(sd, body.planar_speed)
		body.hurdle_eta = LaneRunController.hurdle_eta(body, track)
	body.input_sprint = skill > 0.3 and _want_sprint(pos)
	body.input_jump_held = true
	_maybe_boost(pos)
	_check_stuck(delta, pos, false)


# ------------------------------------------------------------------ lane choice

func _choose_lane(sd: Vector2) -> void:
	if track.fixed_lanes or _obstacle_within(sd, NO_CHANGE_ZONE):
		return
	var cur := track.lane_of(body.global_position)
	var others := _others()
	var best := target_lane
	var best_c := INF
	var keep_c := INF
	for lane in range(1, track.lane_count + 1):
		var c := _lane_cost(lane, cur, sd, others)
		if lane == target_lane:
			keep_c = c
		if c < best_c:
			best_c = c
			best = lane
	var min_gap := lerpf(1.6, 0.7, skill)
	if best != target_lane and best_c < keep_c - 0.3 and _since_change > min_gap:
		target_lane = best
		_since_change = 0.0
		lane_changes += 1


func _lane_cost(lane: int, cur: int, sd: Vector2, others: Array) -> float:
	var d := track.lane_centre(lane)
	# extra distance over the bend metres ahead (vs. lane 1)
	var c: float = _bend_metres(sd.x, 40.0) * (d - track.lane_centre(1)) / (track.kerb_radius + StadiumTrack.MEAS) * _p.inner
	c += 0.25 * absi(lane - target_lane) + (0.0 if lane == target_lane else 0.35)
	for o: RunnerBody in others:
		var osd := track.project(o.global_position)
		var ds := osd.x - sd.x
		var ol := track.lane_of(o.global_position)
		# a runner alongside blocks every lane between us and the target
		if absf(ds) < 1.5 and ol != cur and ol >= mini(cur, lane) and ol <= maxi(cur, lane):
			c += 40.0
		if ol == lane and ds > 0.3 and ds < 7.0:
			var closing := body.target_speed() - o.planar_speed
			if closing > 0.4:
				c += (7.0 - ds) * 0.5 * closing          # would be held up
			elif ds < 4.5:
				c -= _p.draft * (1.0 - 0.5 * body.stamina)   # slipstream: worth more when tired
	c += _obstacle_cost(sd.x, d)
	c += _ball_cost(sd.x, d)
	return c


## ball chutes ahead: the inner lanes get most balls (BallLauncher.hazard); balls already rolling
## cost the lane they will be crossing when we get there
const BALL_FEAR := 7.0            ## metres-equivalent of a likely trip
func _ball_cost(s: float, d: float) -> float:
	var obs := track.obstacles
	if obs == null:
		return 0.0
	var fear: float = BALL_FEAR * _p.get("balls", 1.0) * lerpf(1.3, 0.8, skill)
	var c := 0.0
	for l: BallLauncher in obs.launchers:
		var ahead := l.s_pos - s
		if ahead > -2.0 and ahead < 45.0:
			c += fear * BallLauncher.hazard(d)
	var v := maxf(body.planar_speed, 3.0)
	for b in get_tree().get_nodes_in_group(&"medicine_ball"):
		var bsd := track.project((b as Node3D).global_position)
		var ahead := bsd.x - s
		if ahead < 1.0 or ahead > 25.0:
			continue
		var t := ahead / v
		var vd := (b as RigidBody3D).linear_velocity.dot(track.outward(bsd.x))
		var t_stop := minf(t, absf(vd) / 0.9)
		var dp := bsd.y + vd * t_stop - signf(vd) * 0.45 * t_stop * t_stop
		if absf(dp - d) < 0.8:
			c += fear * 0.35
	return c


func _obstacle_cost(s: float, d: float) -> float:
	var obs := track.obstacles
	if obs == null:
		return 0.0
	var c := 0.0
	for e: Dictionary in obs.entries:
		var ahead: float = e.s - s
		if ahead < 2.0:
			continue
		if ahead > LOOK_DECIDE:
			break
		if d < e.d0 or d > e.d1:
			continue
		match e.kind:
			&"hurdle":
				var gain: float = _p.hurdle_gain * (1.0 if body.boost_meter < 0.99 else 0.3)
				c += -gain + (1.0 - skill) * 1.2 + (0.6 if body.stamina < 0.2 else 0.0)
			&"banner":
				if (e.node as BannerGate).travel <= 0.0:
					c += 0.5 + (1.0 - skill) * 0.8
	return c


func _obstacle_within(sd: Vector2, dist: float) -> bool:
	var obs := track.obstacles
	if obs == null:
		return false
	for e: Dictionary in obs.entries:
		var ahead: float = e.s - sd.x
		if ahead < -0.5:
			continue
		if ahead > dist:
			break
		if e.kind != &"water" and sd.y >= e.d0 - 0.6 and sd.y <= e.d1 + 0.6:
			return true
	return false


## metres of bend (on the measurement line) in [s, s + len]
func _bend_metres(s: float, span: float) -> float:
	var c := track.bend_length()
	var L := track.straight
	var total := track.total()
	var m := 0.0
	for k in [0.0, total]:
		for seg in [Vector2(0.0, c), Vector2(c + L, 2.0 * c + L)]:
			var a := maxf(s, seg.x + k)
			var b := minf(s + span, seg.y + k)
			m += maxf(b - a, 0.0)
	return m


func _others() -> Array:
	var mgr := get_tree().get_first_node_in_group(&"race_manager") as RaceManager
	if mgr == null:
		return []
	return mgr.runners.filter(func(r): return r != body)


# ------------------------------------------------------------------ obstacles

func _plan(i: int) -> Dictionary:
	if not _plans.has(i):
		var sigma := lerpf(0.9, 0.12, skill) * (1.3 if body.stamina < 0.2 else 1.0)
		var plan := {"offset": _rng.randfn(0.0, sigma), "miss": _rng.randf() < lerpf(0.10, 0.008, skill)}
		if absf(plan.offset) > 0.9 or plan.miss:
			obstacle_errors += 1
		_plans[i] = plan
	return _plans[i]


func _obstacle_actions(sd: Vector2, speed: float) -> void:
	var v := maxf(speed, 1.0)
	var obs := track.obstacles
	var want_jump := false
	var want_slide := false
	if obs:
		for i in obs.entries.size():
			var e: Dictionary = obs.entries[i]
			var ahead: float = e.s - sd.x
			if ahead < -0.5:
				continue
			if ahead > 12.0:
				break
			if e.kind == &"water" or sd.y < e.d0 - 0.35 or sd.y > e.d1 + 0.35:
				continue
			if e.kind == &"banner":
				var g := e.node as BannerGate
				var ext := g.banner_extent(ahead / v)
				var lx := g.to_local(body.global_position).x
				if lx < ext.x - 0.45 or lx > ext.y + 0.45:
					continue
			# distance along our own lane (longer than the measurement line on a bend)
			var dist := ahead
			if _bend_metres(sd.x, 0.01) > 0.0:
				dist *= (track.kerb_radius + sd.y) / (track.kerb_radius + StadiumTrack.MEAS)
			if e.kind == &"hurdle":
				dist -= 0.1                       # the entry sits just behind the bar
			var plan := _plan(i)
			if e.kind == &"banner":
				debug_state = "slide under banner"
				var ideal: float = 1.0 + 0.16 * v + plan.offset * 0.5
				if dist < 1.6 and speed < body.slide_min_speed:
					# stopped in front of it (a botched slide): no second mistake, duck under
					plan.miss = false
					plan.offset = 0.0
					want_slide = true
					break
				if not plan.miss and dist < ideal and dist > 0.3 and speed > body.slide_min_speed + 0.3:
					want_slide = true
			else:
				debug_state = "jump %s" % e.kind
				# take off so the top of the flight (feet highest) is over the bar
				var ideal: float = v * body.jump_apex_time() + 0.25 + plan.offset
				if not plan.miss and dist < ideal and dist > 0.6:
					want_jump = true
			break
	# rolling medicine balls: will it be in our lane when we get there?
	var reliability := lerpf(0.25, 1.0, skill)
	for b in get_tree().get_nodes_in_group(&"medicine_ball"):
		var bsd := track.project((b as Node3D).global_position)
		var ahead := bsd.x - sd.x
		if ahead < 0.3 or ahead > 8.0:
			continue
		var t_arr := ahead / v
		var vd := (b as RigidBody3D).linear_velocity.dot(track.outward(bsd.x))
		if absf(bsd.y + vd * t_arr - sd.y) < 0.75 and ahead < v * body.jump_apex_time() + 0.3 and ahead > 0.8:
			if _rng.randf() < reliability * 0.25:          # per step: reacts within a few frames
				want_jump = true
				debug_state = "jump ball"
	if want_jump and _jump_cd <= 0.0:
		body.request_jump()
		_jump_cd = 0.45
	if want_slide and _slide_cd <= 0.0:
		body.request_slide()
		_slide_cd = 1.0


# ------------------------------------------------------------------ stamina

func _want_sprint(pos: Vector3) -> bool:
	if body.winded:
		return false
	var remaining := course.length() * (1.0 - course.progress_of(pos))
	if remaining < _p.kick * lerpf(0.8, 1.0, skill):
		return true
	if body.stamina < 0.15:
		_saving = true
	elif body.stamina > _p.resume:
		_saving = false
	return not _saving
