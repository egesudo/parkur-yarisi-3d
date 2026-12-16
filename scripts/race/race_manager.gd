class_name RaceManager
extends Node
## Owns the race: spawns the 4 runners on the start line, runs the countdown, tracks
## positions (finish order first, then progress along the course), records finish
## times and stages the podium.
##
## States: [INTRO flyover] -> COUNTDOWN -> RACING -> RESULTS
## Also computes the slipstream (draft) of every runner each physics step.

signal state_changed(state: int)
signal countdown_tick(value: int)           # 3, 2, 1, 0 (= GO)
signal runner_finished(runner: RunnerBody, place: int, time: float)
signal results_ready(results: Array)        # [{runner, place, time, finished}]
signal perfect_start(runner: RunnerBody)    # reacted to the gun within the window: a small kick

enum RaceState { COUNTDOWN, RACING, RESULTS, INTRO }

const RUNNER_SCENE := preload("res://scenes/runner/runner.tscn")
const ROSTER := [
	# name           character id                 skill  ai     lane-race style   flag (Flags)
	# (the player's name and flag come from the settings: Settings.player_name / player_flag)
	["Sen", "characters/runner_player", 1.0, false, &"balanced", "TR"],
	["R. Silva", "characters/runner_ai1", 0.92, true, &"front", "BR"],
	["A. Lindqvist", "characters/runner_ai2", 0.82, true, &"draft", "SE"],
	["K. Thompson", "characters/runner_ai3", 0.7, true, &"careful", "JM"],
	["L. García", "characters/runner_ai4", 0.88, true, &"balanced", "ES"],
	["D. Müller", "characters/runner_ai5", 0.85, true, &"front", "DE"],
	["C. Okafor", "characters/runner_ai6", 0.78, true, &"draft", "NG"],
	["E. Rossi", "characters/runner_ai7", 0.64, true, &"careful", "IT"],
]
## start slot of each ROSTER entry: the stronger runners in the middle lanes, as in a real final.
## Courses with fewer start slots (the sky course: 4) race the first ROSTER entries in SLOTS_4.
const SLOTS_8 := [3, 4, 2, 7, 5, 1, 6, 0]
const SLOTS_4 := [1, 0, 2, 3]
## HUD / podium colour per runner = the kit colour of its athlete (tools/blender/models_athlete.py VARIANTS)
const COLORS := [Color(0.86, 0.22, 0.27), Color(0.95, 0.47, 0.16), Color(0.10, 0.72, 0.66), Color(0.62, 0.40, 0.90),
		Color(0.20, 0.70, 0.32), Color(0.30, 0.50, 0.95), Color(0.90, 0.26, 0.60), Color(0.98, 0.84, 0.20)]

@export var course_path: NodePath
@export var camera_path: NodePath
@export var countdown_seconds := 3
@export var all_ai := false                 ## test mode: the player slot is driven by AI too
@export var finish_grace := 12.0            ## seconds to wait for the others after the player finishes
@export var play_intro := true              ## camera flyover before the countdown (if the course has one)
@export var intro_seconds := 5.0
@export var draft_range := 4.5              ## m behind a runner where the slipstream still helps
@export var draft_width := 0.75             ## m sideways
@export var ai_seed := -1                   ## >= 0: reproducible AI decisions (tests)
@export var start_window := 0.25            ## s after the gun in which a sprint press is a perfect start
@export var start_kick := 1.2               ## m/s added by a perfect start
@export var hit_stop_time := 0.05           ## s of near-frozen time when the player stumbles

var course: RaceCourse
var camera: FollowCamera
var runners: Array[RunnerBody] = []
var player: RunnerBody
var state: RaceState = RaceState.COUNTDOWN
var race_time := 0.0
var finish_order: Array[RunnerBody] = []
var finish_times := {}                      # runner -> seconds

var _countdown_left := 0.0
var _last_tick := -1
var _grace_left := -1.0
var _podium_camera: Camera3D
var _flyover: FlyoverCamera
var _start_rng := RandomNumberGenerator.new()
var _started := {}                          # runners that already got (or lost) their start
var _hit_stop_left := 0.0


func _ready() -> void:
	add_to_group(&"race_manager")
	course = get_node(course_path)
	camera = get_node_or_null(camera_path)
	var pm := PauseMenu.new()
	pm.name = "PauseMenu"
	pm.manager = self
	add_child(pm)
	if ShaderWarmup.wanted():
		# browser: compile the shaders behind a loading screen first (see ShaderWarmup)
		set_physics_process(false)
		var w := ShaderWarmup.new()
		w.name = "ShaderWarmup"
		for e in ROSTER:
			w.characters.append(e[1])
		add_child(w)
		await w.finished
		set_physics_process(true)
	if ModeMenu.should_show(self):
		# start screen first; nothing runs until a race is picked
		set_physics_process(false)
		var mm := ModeMenu.new()
		mm.name = "ModeMenu"
		mm.course = course
		mm.chosen.connect(_on_mode_chosen)
		add_child(mm)
	else:
		_spawn_runners.call_deferred()


func _on_mode_chosen(mode: StringName) -> void:
	var st := get_node_or_null(^"/root/Settings")
	if st:
		st.race_mode = mode
	var track := course as StadiumTrack
	if track and track.staggered != (mode == &"400h"):
		track.set_staggered(mode == &"400h")
	set_physics_process(true)
	_spawn_runners()


func _spawn_runners() -> void:
	var lanes: Array = SLOTS_8 if course.start_transforms.size() >= ROSTER.size() else SLOTS_4
	for i in mini(ROSTER.size(), lanes.size()):
		var entry: Array = ROSTER[i]
		var r: RunnerBody = RUNNER_SCENE.instantiate()
		r.name = "Runner_%d" % i                  # display names may hold "." (not allowed in node names)
		r.character_id = entry[1]
		r.display_name = entry[0]
		r.set_meta(&"flag", entry[5])
		# the collision body matches the athlete: capsule as tall as the model, radius and mass
		# from the athlete's build (heavier runners hold their line better in contact)
		var look := AssetLibrary.get_entry(entry[1])
		var kg := clampf(float(look.get("body_mass", 70.0)), 45.0, 110.0)
		r.standing_height = clampf(float(look.get("target_height", 1.8)), 1.55, 2.05)
		r.body_mass = kg
		r.radius = 0.32 * pow(kg / 70.0, 1.0 / 3.0)
		var st := get_node_or_null(^"/root/Settings")
		if i == 0 and st and not all_ai:
			r.display_name = st.player_name
			r.set_meta(&"flag", st.player_flag)
		r.lane_index = lanes[i]
		var start := course.start_transforms[r.lane_index]
		r.transform = Transform3D(Basis(), start.origin)   # the body never rotates; the visual turns
		r.facing = start.basis.z.normalized()
		r.respawn_transform = r.transform
		r.controls_enabled = false
		r.stamina_enabled = course.lane_mode    # the sky course's gaps are built for free sprinting
		if course.lane_mode:
			r.apply_athletics_profile()         # Olympic speeds / hurdling; the sky course stays arcade
			r.on_marks = true
		r.set_meta(&"color", COLORS[i])
		var is_ai: bool = entry[3] or all_ai
		if not is_ai and course.lane_mode:
			var lc := LaneRunController.new()
			lc.name = "PlayerController"
			lc.course = course
			r.add_child(lc)
		elif is_ai:
			var ai: AIController
			if course.lane_mode:
				ai = LaneRacerAI.new()
				(ai as LaneRacerAI).style = entry[4]
			else:
				ai = AIController.new()
			ai.name = "AIController"
			if ai_seed >= 0:
				ai.rng_seed = ai_seed * 16 + i
			ai.skill = entry[2] if entry[3] else 0.95
			ai.lane_offset = course.lane_offsets[r.lane_index]
			ai.course = course
			r.add_child(ai)
			r.sprint_speed *= lerpf(0.95, 1.0, ai.skill)
		else:
			var pc := PlayerController.new()
			pc.name = "PlayerController"
			r.add_child(pc)
		get_parent().add_child(r)
		var fx := RunnerFX.new()
		fx.name = "RunnerFX"
		fx.setup(r, i == 0 and not is_ai)
		get_parent().add_child(fx)
		runners.append(r)
		if i == 0:
			player = r
		if not is_ai and camera:
			r.get_node("PlayerController").camera = camera
	if player and not all_ai:
		player.stumbled.connect(func(_s): hit_stop(hit_stop_time))
	if camera:
		camera.course = course
		camera.track_follow = course.lane_mode
		camera.set_target(player)
		var st := get_node_or_null(^"/root/Settings")
		if course.lane_mode and (st == null or st.get_value("first_person") > 0.5):
			camera.set_mode(FollowCamera.Mode.FIRST_PERSON, false)
	var dbg := get_parent().get_node_or_null("DebugHUD")
	if dbg:
		dbg.runner = player
		dbg.cam = camera
	if course.finish_trigger:
		course.finish_trigger.runner_crossed.connect(_on_finish_crossed)
	var shots := course.intro_shots()
	if play_intro and not shots.is_empty() and camera and DisplayServer.get_name() != "headless":
		state = RaceState.INTRO
		state_changed.emit(state)
		_flyover = FlyoverCamera.new()
		_flyover.name = "FlyoverCamera"
		get_parent().add_child(_flyover)
		_flyover.finished.connect(_start_countdown)
		_flyover.play(shots, camera.active_camera(), intro_seconds)
	else:
		if camera:
			camera.active_camera().make_current()
		_start_countdown()


func _start_countdown() -> void:
	state = RaceState.COUNTDOWN
	_countdown_left = float(countdown_seconds)
	_last_tick = -1
	state_changed.emit(state)


func _physics_process(delta: float) -> void:
	match state:
		RaceState.COUNTDOWN:
			_countdown_left -= delta
			var tick := int(ceil(_countdown_left))
			if tick != _last_tick and tick >= 0:
				_last_tick = tick
				countdown_tick.emit(tick)
			if _countdown_left <= 0.0:
				countdown_tick.emit(0)
				state = RaceState.RACING
				for r in runners:
					r.controls_enabled = true
					r.on_marks = false
				_ai_starts()
				state_changed.emit(state)
		RaceState.RACING:
			race_time += delta
			if race_time <= start_window and not _started.has(player) and player.input_sprint \
					and player.get_node_or_null("PlayerController") and Input.is_action_just_pressed("sprint"):
				_give_start(player)
			_update_drafts()
			if _grace_left > 0.0:
				_grace_left -= delta
				if _grace_left <= 0.0:
					_show_results()


## Slipstream: right behind another runner (same line, a few metres back) the air drag is lower,
## sprinting costs less stamina and the boost meter fills (RunnerBody uses `draft`).
func _update_drafts() -> void:
	for r in runners:
		var best := 0.0
		if r.is_grounded and r.planar_speed > 4.0 and not finish_order.has(r):
			var fwd := course.direction_at(r.global_position)
			if fwd == Vector3.ZERO:
				fwd = r.facing
			for o in runners:
				if o == r:
					continue
				var rel := o.global_position - r.global_position
				rel.y = 0.0
				var ahead := rel.dot(fwd)
				if ahead < 0.6 or ahead > draft_range:
					continue
				if (rel - fwd * ahead).length() > draft_width:
					continue
				best = maxf(best, 1.0 - (ahead - 0.6) / (draft_range - 0.6))
		r.draft = best


## Reaction to the gun: sprint pressed within start_window after GO (held from before does not
## count: anticipating the gun is a false start). AI runners get it with a skill-based chance.
func _ai_starts() -> void:
	_start_rng.seed = ai_seed if ai_seed >= 0 else randi()
	for r in runners:
		var ai := r.get_node_or_null("AIController") as AIController
		if ai and _start_rng.randf() < lerpf(0.1, 0.55, ai.skill):
			_give_start(r)


func _give_start(r: RunnerBody) -> void:
	_started[r] = true
	r.apply_central_impulse(r.facing * r.mass * start_kick)
	perfect_start.emit(r)


## Hit-stop: a few hundredths of a second of near-frozen time sells an impact. The only place
## that touches Engine.time_scale; real-time timer so it always ends.
func hit_stop(seconds: float) -> void:
	if all_ai or seconds <= 0.0 or Engine.time_scale < 1.0:
		return
	Engine.time_scale = 0.05
	await get_tree().create_timer(seconds, true, false, true).timeout
	Engine.time_scale = 1.0


func _exit_tree() -> void:
	Engine.time_scale = 1.0


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("skip") and state == RaceState.INTRO and _flyover:
		_flyover.skip()
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("restart") and state == RaceState.RESULTS:
		get_tree().reload_current_scene()


## Live standings: finished runners in finish order, then by distance along the course.
func standings() -> Array[RunnerBody]:
	var rest: Array[RunnerBody] = []
	for r in runners:
		if not finish_order.has(r):
			rest.append(r)
	rest.sort_custom(func(a, b): return course.progress_of(a.global_position) > course.progress_of(b.global_position))
	var out: Array[RunnerBody] = []
	out.append_array(finish_order)
	out.append_array(rest)
	return out


func position_of(r: RunnerBody) -> int:
	return standings().find(r) + 1


func progress_of(r: RunnerBody) -> float:
	return 1.0 if finish_order.has(r) else course.progress_of(r.global_position)


func _on_finish_crossed(r: RunnerBody) -> void:
	if state != RaceState.RACING or finish_order.has(r):
		return
	if course.requires_all_checkpoints and r.checkpoint_index < course.checkpoints.size() - 1:
		return   # a lap course: crossing the line early (start, cut back) does not count
	finish_order.append(r)
	finish_times[r] = race_time
	r.controls_enabled = false
	runner_finished.emit(r, finish_order.size(), race_time)
	if finish_order.size() == runners.size():
		_show_results.call_deferred()
	elif r == player and _grace_left < 0.0:
		_grace_left = finish_grace
	if r == player and camera and DisplayServer.get_name() != "headless":
		camera.broadcast_finish()


func _show_results() -> void:
	if state == RaceState.RESULTS:
		return
	state = RaceState.RESULTS
	var results := []
	var order := standings()
	for i in order.size():
		var r := order[i]
		results.append({"runner": r, "place": i + 1, "time": finish_times.get(r, -1.0), "finished": finish_times.has(r)})
		r.controls_enabled = false
	_stage_podium(order)
	state_changed.emit(state)
	results_ready.emit(results)


func _stage_podium(order: Array[RunnerBody]) -> void:
	if course.podium_spots.is_empty():
		return
	var face := course.podium_transform.basis   # podium faces the camera placed in front of it
	for i in order.size():
		var r := order[i]
		if i < 3:
			r.teleport(Transform3D(Basis(), course.podium_spots[i] + Vector3(0, 0.05, 0)))   # body stays unrotated (rotation is locked; the visual turns)
			r.facing = face * Vector3(0, 0, 1)
		else:
			r.teleport(Transform3D(Basis(), course.podium_transform * Vector3(-4.2, 0.05, 1.8)))
			r.facing = face * Vector3(0, 0, 1)
	if DisplayServer.get_name() == "headless":
		return
	_podium_camera = Camera3D.new()
	_podium_camera.fov = 55.0
	get_parent().add_child(_podium_camera)
	# aim right of the podium so it sits in the left part of the screen (results panel is on the right)
	var center := course.podium_transform * Vector3(2.8, 1.6, 0)
	var eye := course.podium_transform * Vector3(2.8, 3.2, 8.5)
	_podium_camera.look_at_from_position(eye, center)
	_podium_camera.current = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
