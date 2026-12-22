class_name RunnerVisual
extends Node3D
## Loads the runner's character model, turns it to face the movement and drives its
## animation from the physics state.
##
## Animation graph (built in code so any model with the mapped clips works):
##
##   [Idle | Jog | Run | Sprint]  BlendSpace1D on horizontal speed
##           -> TimeScale (step frequency from speed, so the planted foot doesn't slide)
##           -> Add2 "tired" (fatigue form: shoulders up, chin up, elbows closed)
##           -> TimeSeek (re-phases the stride on landing)
##           -> Transition "state": loco / jump / jump_r / fall / slide / stumble / set  (cross-fades)
##           -> output
##
## The generated athletes' gait clips (tools/blender/models_athlete.py, LOCO) all have the same
## length, so the blend is phase-locked; each was built for one speed with its real cycle time.
## Between those speeds the cycle time is interpolated, above the sprint the stride stays and
## the frequency rises. The whole body leans like an inverted pendulum: tan(lean) = a / g,
## forward when accelerating out of the blocks, inward on the bends.
##
## Hurdling (stadium): every athlete has a stronger lead leg (registry "lead_leg"). Over the last
## strides before a barrier the cadence is nudged (+-12 %) so the take-off comes from the trail
## leg and the lead leg attacks the bar (Hurdle = left lead, Hurdle_R = right lead); a runner who
## still arrives on the wrong foot hurdles with the other leg, like a real alternate-leg hurdler.
##
## Models without animation clips fall back to a procedural pose (lean, squash, tilt).

## a foot of the animated model touched down (world position of the ball of the foot,
## 0 = left / 1 = right): footstep sound and track dust follow the real contacts
signal foot_strike(pos: Vector3, side: int)

@export var turn_rate := 12.0          ## 1/s, how fast the model turns to face movement
@export var lean_amount := 0.03        ## radians per m/s^2 of acceleration
@export var max_lean := 0.3                ## rigged models use 60 % of this (the clips already lean)
@export var state_xfade := 0.14        ## seconds of blending between states

var body: RunnerBody
var model: Node3D
var pose: Node3D
var anim_tree: AnimationTree
var animated := false
var look: AthleteLook                  ## skin / cloth / hair shaders, sweat and exertion

var _prev_velocity := Vector3.ZERO
var _lean := Vector2.ZERO
var _squash := 0.0
var _pose_tilt := 0.0
var _wobble_t := 0.0
var _anim_state := "loco"
var _tired := 0.0
var _skel: Skeleton3D
var _head_bone := -1
var _toe := PackedInt32Array([-1, -1])
var _foot_up := [false, false]
var _clips := {}                       # logical name -> clip name in the model
var _gait := false                     # model has the phase-locked Jog/Run/Sprint set
var lead_leg := 1                      ## hurdling lead leg: 1 = left, -1 = right (registry)
var _phase := 0.0                      # gait phase of the loco blend, tracked alongside the tree
var _stride_k := 1.0                   # athlete height / clip design height: taller = longer stride
var _acc_fwd := 0.0                    # smoothed forward acceleration (m/s^2)
var _land_dip := 0.0                   # trunk pitch after a landing (rad), decays
## beyond this distance from the camera the athlete casts no shadow (a few pixels tall: the
## shadow passes cost more than they show)
const SHADOW_FAR := 35.0
var _shadow_meshes: Array[GeometryInstance3D] = []
var _shadow_saved: Array = []          # casting mode per mesh while switched off, else empty
var _shadow_t := 0.0

## design speed (m/s) and cycle time (s per 2 steps) of the generated gait clips (LOCO)
const GAIT_SPEED := {"jog": 4.0, "run": 7.5, "sprint": 10.2}
const GAIT_PERIOD := {"jog": 0.70, "run": 0.567, "sprint": 0.467}
const GAIT_CLIP_LEN := 40.0 / 60.0
## gait phase (0 = left forefoot touchdown, 0.5 = right) at the ideal take-off for each lead leg:
## late stance of the trail leg
const TAKEOFF_PHASE := {1: 0.62, -1: 0.12}
const STRIDE_ADJUST := 0.12                  ## max cadence change while adjusting the strides
const STRIDE_WINDOW := 2.6                   ## s before the take-off the adjustment starts


func _ready() -> void:
	body = get_parent() as RunnerBody
	if body == null:
		push_error("RunnerVisual must be a child of a RunnerBody")
		return
	pose = Node3D.new()
	pose.name = "Pose"
	add_child(pose)
	model = AssetLibrary.instantiate(body.character_id)
	pose.add_child(model)
	look = AthleteLook.new()
	look.name = "Look"
	add_child(look)
	look.setup(model)
	body.landed.connect(_on_landed)
	body.jumped.connect(func(): _squash = -0.1 * (0.25 if animated else 1.0))
	_setup_animation()
	for g in model.find_children("*", "GeometryInstance3D", true, false):
		# an athlete with a shadow body (athlete_import.gd) casts its shadow with that alone
		if (g as GeometryInstance3D).cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			_shadow_meshes.append(g as GeometryInstance3D)
	var sk := model.find_children("*", "Skeleton3D", true, false)
	if animated and not sk.is_empty():
		_skel = sk[0]
		_toe[0] = _skel.find_bone("LeftToes")
		_toe[1] = _skel.find_bone("RightToes")
		_head_bone = _skel.find_bone("Head")
		foot_strike.connect(func(_p: Vector3, side: int) -> void: look.strike(side, body.planar_speed))


## true if foot_strike is emitted (rigged athlete with toe bones)
func has_foot_contacts() -> bool:
	return _skel != null and _toe[0] >= 0 and _toe[1] >= 0


func _on_landed(impact_speed: float) -> void:
	# squash & stretch suits the procedural fallback; a rigged human only gets a hint of it
	var k := 0.25 if animated else 1.0
	_squash = clampf(impact_speed * 0.02, 0.0, 0.22) * k
	if animated and body.athletics:
		# touchdown after a barrier: the trunk carries on forward over the landing leg
		_land_dip = clampf(impact_speed * 0.03, 0.0, 0.1)


# ------------------------------------------------------------------ animation tree

func _setup_animation() -> void:
	var players := model.find_children("*", "AnimationPlayer", true, false)
	if players.is_empty():
		return
	var ap := players[0] as AnimationPlayer
	var wanted: Dictionary = AssetLibrary.get_animation_map(body.character_id)
	var available := ap.get_animation_list()
	var entry := AssetLibrary.get_entry(body.character_id)
	lead_leg = -1 if str(entry.get("lead_leg", "left")) == "right" else 1
	_stride_k = clampf(float(entry.get("target_height", 1.8)) / 1.8, 0.85, 1.15)
	for key in ["idle", "jog", "run", "sprint", "jump", "hurdle", "hurdle_r", "fall", "slide", "stumble", "set", "tired"]:
		var clip := _find_clip(available, String(wanted.get(key, key)), key)
		if not clip.is_empty():
			_clips[key] = clip
	if not (_clips.has("idle") and _clips.has("run")):
		push_warning("RunnerVisual: '%s' has no Idle/Run clips, using procedural pose" % body.character_id)
		return
	# fill gaps with the closest clip so the graph is always complete
	_gait = _clips.has("jog") and _clips.has("sprint")
	if body.athletics and _clips.has("hurdle"):
		_clips["jump"] = _clips["hurdle"]       # stadium: hurdling technique over every barrier
		_clips["jump_r"] = _clips.get("hurdle_r", _clips["hurdle"])
	var fallback := {"sprint": "run", "jump": "fall", "jump_r": "jump", "fall": "idle", "slide": "idle", "stumble": "fall", "set": "idle"}
	for key in fallback:
		if not _clips.has(key):
			_clips[key] = _clips.get(fallback[key], _clips["idle"])
	for key in _clips:
		var a := ap.get_animation(_clips[key])
		if a:
			a.loop_mode = Animation.LOOP_NONE if key in ["jump", "jump_r", "hurdle", "hurdle_r"] else Animation.LOOP_LINEAR

	var bt := AnimationNodeBlendTree.new()
	var loco := AnimationNodeBlendSpace1D.new()
	loco.min_space = 0.0
	loco.max_space = body.sprint_speed + 4.0
	loco.sync = true
	loco.add_blend_point(_anim_node("idle"), 0.0, -1, &"idle")
	if _gait:
		loco.max_space = 14.0
		for key in ["jog", "run", "sprint"]:
			loco.add_blend_point(_anim_node(key), GAIT_SPEED[key], -1, StringName(key))
	else:
		loco.add_blend_point(_anim_node("run"), body.run_speed, -1, &"run")
		loco.add_blend_point(_anim_node("sprint"), body.sprint_speed, -1, &"sprint")
	bt.add_node("loco", loco, Vector2(0, 0))
	bt.add_node("seek", AnimationNodeTimeSeek.new(), Vector2(100, 0))
	bt.connect_node("seek", 0, "loco")
	bt.add_node("cadence", AnimationNodeTimeScale.new(), Vector2(200, 0))
	bt.connect_node("cadence", 0, "seek")
	var loco_out := "cadence"
	if _clips.has("tired"):
		bt.add_node("tired_pose", _anim_node("tired"), Vector2(200, -120))
		bt.add_node("tired", AnimationNodeAdd2.new(), Vector2(300, 0))
		bt.connect_node("tired", 0, "cadence")
		bt.connect_node("tired", 1, "tired_pose")
		loco_out = "tired"

	var tr := AnimationNodeTransition.new()
	tr.xfade_time = state_xfade
	var states := ["loco", "jump", "jump_r", "fall", "slide", "stumble", "set"]
	tr.input_count = states.size()
	for i in states.size():
		tr.set_input_name(i, states[i])
	bt.add_node("state", tr, Vector2(400, 0))
	bt.connect_node("state", 0, loco_out)
	for i in range(1, states.size()):
		bt.add_node(states[i], _anim_node(states[i]), Vector2(200, 120 * i))
		bt.connect_node("state", i, states[i])
	bt.connect_node("output", 0, "state")

	anim_tree = AnimationTree.new()
	anim_tree.name = "AnimationTree"
	anim_tree.tree_root = bt
	ap.add_sibling(anim_tree)
	anim_tree.anim_player = anim_tree.get_path_to(ap)
	# advanced by _process, once per rendered frame: at 20 fps a browser runs several physics
	# steps per frame, and only the last pose of them was ever seen
	anim_tree.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	anim_tree.active = true
	animated = true


func _anim_node(key: String) -> AnimationNodeAnimation:
	var n := AnimationNodeAnimation.new()
	n.animation = _clips[key]
	return n


func _find_clip(available: PackedStringArray, preferred: String, key: String) -> String:
	if preferred in available:
		return preferred
	for a in available:   # exact names first ("Hurdle" must not pick "Hurdle_R")
		if a.to_lower() == preferred.to_lower() or a.to_lower().ends_with("|" + preferred.to_lower()):
			return a
	for a in available:   # tolerant matching: "Armature|Run", "run_loop", "Running" ...
		var low := a.to_lower()
		if low == preferred.to_lower() or low.ends_with("|" + preferred.to_lower()) or low.begins_with(key):
			return a
	return ""


func _update_animation(delta: float) -> void:
	var speed := body.planar_speed
	var target := "loco"
	match body.state:
		RunnerBody.State.STUMBLING:
			target = "stumble"
		RunnerBody.State.SLIDING:
			target = "slide"
		RunnerBody.State.AIRBORNE when body.athletics:
			# a hurdle clearance is one movement from take-off to touchdown, led by the leg
			# opposite the take-off foot
			if body.air_time < 0.95 and _anim_state in ["jump", "jump_r"]:
				target = _anim_state
			elif body.air_time < 0.95 and body.linear_velocity.y > 0.5:
				target = "jump" if _takeoff_lead() == 1 else "jump_r"
			elif body.air_time > 0.12:
				target = "fall"
			else:
				target = "loco"
		RunnerBody.State.AIRBORNE:
			if body.linear_velocity.y > 0.5 and body.air_time < 0.6:
				target = "jump"
			elif body.air_time > 0.12:
				target = "fall"
			else:
				target = _anim_state if _anim_state in ["jump", "fall"] else "loco"
	if body.on_marks and body.planar_speed < 0.3:
		target = "set"
	if target != _anim_state:
		if target == "loco":
			# the loco blend restarts on re-entry: after a hurdle, from the lead leg's touchdown
			var ph := 0.0
			if _anim_state == "jump_r":
				ph = 0.5
			_phase = ph + 0.02
			anim_tree.set("parameters/seek/seek_request", _phase * GAIT_CLIP_LEN)
		_anim_state = target
		anim_tree.set("parameters/state/transition_request", target)
	anim_tree.set("parameters/loco/blend_position", speed)
	var scale := _drive_cadence(_cadence(speed)) * _stride_adjust(speed)
	anim_tree.set("parameters/cadence/scale", scale)
	if _anim_state == "loco":
		_phase = fposmod(_phase + delta * scale / GAIT_CLIP_LEN, 1.0)
	if _clips.has("tired"):
		var tired := 1.0 if body.winded else smoothstep(0.45, 0.08, body.stamina)
		if not body.stamina_enabled:
			tired = 0.0
		_tired = lerpf(_tired, tired, 1.0 - exp(-6.0 * delta))
		anim_tree.set("parameters/tired/add_amount", _tired)
	anim_tree.advance(delta)


## out of the blocks (drive phase): short, quick steps - the step rate is near its maximum
## from the first strides although the speed is still low
func _drive_cadence(c: float) -> float:
	if not _gait or not body.athletics:
		return c
	var drive := clampf((_acc_fwd - 1.5) / 5.0, 0.0, 1.0) * 0.7
	return lerpf(c, maxf(c, GAIT_CLIP_LEN / (GAIT_PERIOD.sprint * 1.05 * _stride_k)), drive)


## lead leg for a take-off now: the trail leg is the one in (or just out of) stance
func _takeoff_lead() -> int:
	if not _gait:
		return lead_leg
	# the stronger leg leads unless the take-off foot is clearly the wrong one (> 0.3 cycle off)
	return lead_leg if absf(_wrap(_phase - TAKEOFF_PHASE[lead_leg])) < 0.3 else -lead_leg


## cadence factor over the last strides before a barrier: arrive at the take-off with the
## trail leg planted so the stronger leg leads
func _stride_adjust(speed: float) -> float:
	var eta := body.hurdle_eta
	if not _gait or not body.athletics or _anim_state != "loco" or eta < 0.05 or eta > STRIDE_WINDOW or speed < 3.0:
		return 1.0
	var cycles := eta * _cadence(speed) / GAIT_CLIP_LEN    # strides (x2) left before take-off
	var err := _wrap(TAKEOFF_PHASE[lead_leg] - (_phase + cycles))
	return 1.0 + clampf(err / cycles, -STRIDE_ADJUST, STRIDE_ADJUST)


static func _wrap(x: float) -> float:
	return fposmod(x + 0.5, 1.0) - 0.5


## playback rate of the locomotion blend: real step frequency at this speed
func _cadence(speed: float) -> float:
	if not _gait:
		var c := 1.0
		if speed > body.sprint_speed:
			c = speed / body.sprint_speed
		elif speed > 0.5 and speed < body.run_speed * 0.6:
			c = lerpf(0.8, 1.0, speed / (body.run_speed * 0.6))
		return c
	var js: float = GAIT_SPEED.jog
	var rs: float = GAIT_SPEED.run
	var ss: float = GAIT_SPEED.sprint
	var period: float
	if speed >= ss:
		period = ss * GAIT_PERIOD.sprint / speed          # stride kept, frequency rises
	elif speed >= rs:
		period = lerpf(GAIT_PERIOD.run, GAIT_PERIOD.sprint, (speed - rs) / (ss - rs))
	elif speed >= js:
		period = lerpf(GAIT_PERIOD.jog, GAIT_PERIOD.run, (speed - js) / (rs - js))
	else:
		period = minf(js * GAIT_PERIOD.jog / maxf(speed, 0.1), 1.25)
	return GAIT_CLIP_LEN / (period * _stride_k)


## the ball of a foot comes down to the ground (it rests at 3 cm in the gait clips' stance)
func _detect_strikes(delta: float) -> void:
	var on_ground := body.is_grounded and body.state == RunnerBody.State.GROUNDED and _anim_state == "loco"
	var inv := model.global_transform.affine_inverse()
	for side in 2:
		var p := _skel.global_transform * _skel.get_bone_global_pose(_toe[side]).origin
		var h := (inv * p).y
		if h > 0.09:
			_foot_up[side] = true
		elif h < 0.05 and _foot_up[side]:
			_foot_up[side] = false
			if on_ground and body.planar_speed > 1.5:
				foot_strike.emit(p, side)
				# seen half a frame after the touchdown on average
				var late := 0.5 * delta * _cadence(body.planar_speed) / GAIT_CLIP_LEN
				_phase = fposmod(_phase + 0.5 * _wrap(0.5 * side + 0.03 + late - _phase), 1.0)


# ------------------------------------------------------------------ per rendered frame

## Pose, foot contacts and shader motion. The node transforms (turning, leaning) stay in the
## physics step below, so physics interpolation keeps smoothing them.
func _process(delta: float) -> void:
	if body == null or delta <= 0.0:
		return
	_update_shadow(delta)
	if animated:
		_update_animation(delta)
		if has_foot_contacts():
			_detect_strikes(delta)
	look.update(delta, body.planar_speed, body.stamina if body.stamina_enabled else 1.0)
	if _head_bone >= 0 and look.is_enabled():
		# interpolated: physics steps per frame vary, the raw position would jerk the hair
		var xf := _skel.get_global_transform_interpolated()
		look.update_motion(delta, xf * _skel.get_bone_global_pose(_head_bone).origin, xf.basis, body.planar_speed)


# ------------------------------------------------------------------ per physics step

func _physics_process(delta: float) -> void:
	if body == null:
		return
	# yaw toward the facing direction (model forward = +Z)
	var f := body.facing
	if f.length() > 0.01:
		rotation.y = lerp_angle(rotation.y, atan2(f.x, f.z), 1.0 - exp(-turn_rate * delta))

	# lean from horizontal acceleration in the model's frame
	var v := body.linear_velocity
	var acc := (v - _prev_velocity) / maxf(delta, 1e-4)
	_prev_velocity = v
	var local_acc := global_transform.basis.inverse() * Vector3(acc.x, 0, acc.z)
	var ml := max_lean * (0.6 if animated else 1.0)
	var target_lean := Vector2(clampf(local_acc.z * lean_amount, -ml, ml),
							   clampf(-local_acc.x * lean_amount, -ml, ml))
	if animated and _gait:
		# inverted pendulum: the line from the foot to the centre of mass tilts by atan(a / g),
		# forward out of the blocks (~30 deg) and into the bend (~15 deg at 10 m/s on a 37 m radius)
		# drive phase out of the blocks up to ~42 deg; braking leans back only a little
		target_lean = Vector2(clampf(atan2(local_acc.z, 9.81), -0.12, 0.72),
							  clampf(atan2(-local_acc.x, 9.81), -0.32, 0.32))
	_acc_fwd = lerpf(_acc_fwd, local_acc.z if body.is_grounded else _acc_fwd, 1.0 - exp(-6.0 * delta))
	if not body.is_grounded or body.state != RunnerBody.State.GROUNDED:
		target_lean = Vector2.ZERO
	_lean = _lean.lerp(target_lean, 1.0 - exp(-8.0 * delta))

	if not animated:
		_procedural_pose(delta)

	_squash = lerpf(_squash, 0.0, 1.0 - exp(-10.0 * delta))
	var sy := 1.0 - _squash
	var sxz := 1.0 / sqrt(maxf(sy, 0.1))
	pose.scale = Vector3(sxz, sy, sxz)
	_land_dip = lerpf(_land_dip, 0.0, 1.0 - exp(-7.0 * delta))
	pose.rotation.x = _lean.x + _pose_tilt + _land_dip
	pose.rotation.z = _lean.y + (sin(_wobble_t * 0.7) * 0.3 if (not animated and body.state == RunnerBody.State.STUMBLING) else 0.0)


func _update_shadow(delta: float) -> void:
	_shadow_t -= delta
	if _shadow_t > 0.0:
		return
	_shadow_t = 0.3
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var far := cam.global_position.distance_to(global_position) > SHADOW_FAR
	if far and _shadow_saved.is_empty():
		for g in _shadow_meshes:
			_shadow_saved.append(g.cast_shadow)
			if g.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
				g.visible = false
			else:
				g.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	elif not far and not _shadow_saved.is_empty():
		for i in _shadow_meshes.size():
			_shadow_meshes[i].cast_shadow = _shadow_saved[i]
			_shadow_meshes[i].visible = true
		_shadow_saved.clear()


func _procedural_pose(delta: float) -> void:
	var target_tilt := 0.0
	match body.state:
		RunnerBody.State.SLIDING:
			target_tilt = -1.15
		RunnerBody.State.STUMBLING:
			_wobble_t += delta * 18.0
			target_tilt = 0.45 + sin(_wobble_t) * 0.25
	_pose_tilt = lerpf(_pose_tilt, target_tilt, 1.0 - exp(-14.0 * delta))
	pose.position.y = 0.25 * absf(_pose_tilt) if body.state == RunnerBody.State.SLIDING else lerpf(pose.position.y, 0.0, 0.3)
