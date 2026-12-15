class_name RunnerBody
extends RigidBody3D
## Physics-driven runner shared by the player and the AI.
##
## The body is a real rigid body (mass, momentum, gravity, collisions handled by Jolt).
## Nothing sets the velocity directly: every frame we compute the acceleration the
## runner's legs *want*, then limit it by what the ground can transmit:
##
##     a_max = min(leg_strength, mu_ground * g * cos(slope))      (Coulomb friction)
##
## so on ice (mu ~ 0.06) you accelerate, brake and turn slowly and keep sliding; on a
## moving platform the target velocity is relative to the platform. Gravity, air drag
## and every collision impulse come from the physics engine itself.
##
## A controller (player input or AI) writes the `input_*` fields each physics frame and
## calls request_jump() / request_slide().

signal jumped
signal landed(impact_speed: float)
signal impacted(strength: float, direction: Vector3)   # strength 0..1, for camera shake / FX
signal stumbled(strength: float)
signal slide_started
signal slide_ended
signal respawned
signal exhausted                    # stamina ran out: no sprint until it recovers
signal boost_fired
signal boost_gained(meter: float)   # a boost segment just filled up
signal obstacle_passed(kind: StringName, clean: bool)   # emitted by TrackObstacles

enum State { GROUNDED, AIRBORNE, SLIDING, STUMBLING }

@export_group("Body")
@export var character_id := "characters/runner_player"
@export var body_mass := 70.0                ## kg
@export var gravity_mult := 1.8              ## gravity scale for a snappier (still physical) arc
@export var standing_height := 1.8
@export var sliding_height := 0.9
@export var radius := 0.32             ## human athlete (shoulders ~0.45 m wide)
@export var drag_coefficient := 0.005        ## 0.5 * rho * Cd * A / m   (quadratic air drag)

@export_group("Running")
@export var run_speed := 7.5                 ## m/s
@export var sprint_speed := 10.5             ## m/s
@export var leg_strength := 22.0             ## max acceleration the legs can produce (m/s^2)
@export var accel_response := 8.0            ## 1/s - how hard we chase the target velocity
@export var air_accel := 5.0                 ## m/s^2 air control
@export var max_ground_angle := 50.0         ## degrees
@export var drive_power := 0.0               ## W/kg of forward drive, 0 = unlimited: a_fwd <= P / v (sprint acceleration curve)

@export_group("Jump")
@export var jump_height := 1.4               ## m (with button held)
@export var coyote_time := 0.12              ## s - can still jump after leaving a ledge
@export var jump_buffer_time := 0.15         ## s - jump pressed slightly before landing still counts
@export var short_hop_gravity := 1.2         ## extra g while rising with jump released

@export_group("Slide")
@export var slide_min_speed := 4.0
@export var slide_boost := 2.5               ## m/s added when the slide starts
@export var slide_friction_mult := 0.22      ## sliding (kinetic) friction is lower than running grip
@export var slide_duration := 0.9
@export var slide_steer_accel := 3.0
@export var crawl_speed := 2.0               ## when stuck under something low
@export var duck_time := 1.2                 ## a slide asked for below slide_min_speed: duck and crawl under

@export_group("Impacts")
@export var impact_min_dv := 2.5             ## m/s unexpected velocity change -> impact feedback
@export var stumble_dv := 5.5                ## m/s -> stumble
@export var stumble_time := 0.75
@export var knockback_mult := 0.5            ## extra fling on hard hits
@export var kill_y := -25.0

@export_group("Stamina & boost")
@export var stamina_enabled := true
@export var sprint_drain := 0.10             ## stamina / s while sprinting (full tank ~ 10 s of sprint)
@export var run_regen := 0.04                ## stamina / s while running at normal pace
@export var jog_regen := 0.16                ## stamina / s while easing off
@export var jump_cost := 0.03
@export var winded_until := 0.3              ## after running dry, sprint comes back at this level
@export var winded_speed_mult := 0.92        ## an exhausted runner is a little slower
@export var draft_drag_cut := 0.5            ## drag reduction right behind another runner
@export var draft_boost_gain := 0.11         ## boost meter / s at full draft
@export var passive_boost_gain := 0.012      ## boost meter / s from the crowd's energy
@export var boost_segments := 3
@export var boost_kick := 2.2                ## m/s instant push
@export var boost_extra_speed := 3.0         ## m/s above the target speed, decays over boost_time
@export var boost_time := 2.4

@export_group("Water")
@export var water_drag := 0.7                ## horizontal drag per metre of leg in water (1/m)
@export var water_grip_loss := 0.75          ## leg drive lost at full depth (bad footing, water resistance)

# ---- inputs (written by the controller) -----------------------------------------
var input_move := Vector3.ZERO      ## world space, y ignored, length <= 1
var input_sprint := false
var input_jump_held := false

# ---- read-only state --------------------------------------------------------------
var state: State = State.AIRBORNE
var is_grounded := false
var ground_normal := Vector3.UP
var ground_friction := 1.0
var ground_surface: StringName = &"normal"
var ground_collider: Object = null
var ground_velocity := Vector3.ZERO
var facing := Vector3.BACK            ## +Z: model forward convention
var planar_speed := 0.0
var air_time := 0.0
var last_impact_strength := 0.0
## seconds until this runner's ideal take-off for the next barrier in its path (INF: none
## ahead). Set every step by its controller; the visual uses it to adjust the last strides
## so the athlete takes off from the trail leg and leads with the stronger one.
var hurdle_eta := INF
## athletics flight: the legs fold under the body (lead leg up, trail leg round), so the bottom
## of the collision capsule rises above the feet. Metres; 0 on the ground.
var leg_tuck := 0.0
const TUCK_MAX := 0.6               ## at the top of the flight (hip ~0.4 m up, lowest foot ~1 m)
const TUCK_RATE := 1.6              ## tuck per metre risen: unfolds as the body comes down
var _takeoff_y := 0.0
## after the finish line an athlete coasts down (~2.5 m/s^2, ~20 m) instead of stopping dead
const FINISH_BRAKE := 2.5
## height of the next barrier in the runner's path (set with hurdle_eta): the athletics jump
## rises just enough for the folded legs to clear it with ~14 cm to spare
var next_barrier_height := 0.84

var respawn_transform := Transform3D.IDENTITY
var lane_index := 0                  ## start lane, also used for checkpoint respawn offsets
var checkpoint_index := -1
var display_name := "Koşucu"
var controls_enabled := true         ## false during countdown / after the finish
var athletics := false               ## stadium race: Olympic-realistic speeds and jumps (apply_athletics_profile)
var on_marks := false                ## crouched in the blocks, waiting for the gun
var stamina := 1.0                   ## 0..1
var winded := false                  ## ran dry: no sprint until stamina >= winded_until
var boost_meter := 0.0               ## 0..1, boost_segments charges
var draft := 0.0                     ## 0..1, written by the RaceManager (slipstream of a runner ahead)
var sprinting := false               ## actually sprinting this step (input + stamina)
var stumble_count := 0               ## every stumble (collision or trip) increments this
var water_level := 0.0               ## water surface height above the pit floor under the runner (WaterPit)
var water_floor := 0.0               ## y of the water's surface; feet below it are wet

var _g := 9.81
var _jump_buffer := 0.0
var _coyote := 0.0
var _jump_lock := 0.0
var _jumping := false
var _slide_timer := 0.0
var _ducking := false
var _stumble_timer := 0.0
var _stumble_cooldown := 0.0
var _expected_velocity := Vector3.ZERO
var _has_expected := false
var _pending_respawn := false
var _pending_transform = null        # Transform3D or null (teleport request)
var _speed_bonus := 0.0              # m/s added to the target speed after a boost, decays
var _bonus_decay := 0.0
var _pending_boost := Vector3.ZERO
var _slide_buffer := 0.0
var _pending_trip := 0.0

var _shape: CapsuleShape3D
var _shape_node: CollisionShape3D
var _probe_shape := SphereShape3D.new()
var _probe := PhysicsShapeQueryParameters3D.new()
var _head_shape := SphereShape3D.new()
var _head_query := PhysicsShapeQueryParameters3D.new()


func _ready() -> void:
	mass = body_mass
	gravity_scale = gravity_mult
	lock_rotation = true
	continuous_cd = true
	can_sleep = false
	linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	linear_damp = 0.0
	custom_integrator = false
	# The runner's own friction is 0: grip is computed by the controller from the
	# *ground's* friction, and walls don't "catch" the capsule.
	var pm := PhysicsMaterial.new()
	pm.friction = 0.0
	pm.bounce = 0.0
	physics_material_override = pm
	collision_layer = Layers.RUNNER
	collision_mask = Layers.RUNNER_MASK

	_g = float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.81)) * gravity_mult
	_setup_shape()
	_probe_shape.radius = radius * 0.95
	_probe.shape = _probe_shape
	_probe.exclude = [get_rid()]
	_probe.collision_mask = collision_mask
	_head_shape.radius = radius * 0.9
	_head_query.shape = _head_shape
	_head_query.exclude = [get_rid()]
	_head_query.collision_mask = collision_mask
	if respawn_transform == Transform3D.IDENTITY:
		respawn_transform = global_transform


func _setup_shape() -> void:
	_shape_node = get_node_or_null("Shape")
	if _shape_node == null:
		_shape_node = CollisionShape3D.new()
		_shape_node.name = "Shape"
		add_child(_shape_node)
	_shape = CapsuleShape3D.new()   # own instance: we resize it while sliding
	_shape.radius = radius
	_shape_node.shape = _shape
	_set_height(standing_height)


func _set_height(h: float) -> void:
	leg_tuck = 0.0
	_shape.height = h
	_shape_node.position = Vector3(0, h * 0.5, 0)   # feet stay at the body origin


## the capsule's bottom lifted by `t` (legs folded), its top kept at standing height
func _set_tuck(t: float) -> void:
	leg_tuck = t
	_shape.height = maxf(standing_height - t, radius * 2.0 + 0.05)
	_shape_node.position = Vector3(0, standing_height - _shape.height * 0.5, 0)


# ---- controller API -----------------------------------------------------------------

func request_jump() -> void:
	_jump_buffer = jump_buffer_time


## buffered like the jump: pressed a moment before landing still slides on touch-down
func request_slide() -> void:
	_slide_buffer = jump_buffer_time


func respawn() -> void:
	_pending_respawn = true


## Instant move (podium, race restart). Velocity is cleared.
func teleport(xf: Transform3D) -> void:
	_pending_transform = xf


## Speed pad / booster: instant velocity change + a temporarily higher target speed
## so the legs do not immediately brake the runner back to sprint speed.
func boost(direction: Vector3, forward_speed: float, up_speed := 0.0, duration := 1.5) -> void:
	var d := Vector3(direction.x, 0.0, direction.z).normalized()
	_pending_boost += d * forward_speed + Vector3.UP * up_speed
	_speed_bonus = maxf(_speed_bonus, forward_speed)
	_bonus_decay = _speed_bonus / maxf(duration, 0.1)


## Legs caught by an obstacle (hurdle bar, rolling ball at the feet): the body itself barely
## changes velocity in such a contact (the obstacle is light), but a real athlete loses the
## stride: speed drops and the runner stumbles. strength 0..1.
func trip(strength: float) -> void:
	_pending_trip = maxf(_pending_trip, clampf(strength, 0.05, 1.0))


## depth of the runner's feet in water (m)
func wet_depth() -> float:
	if water_level <= 0.0:
		return 0.0
	return clampf(water_level - maxf(global_position.y - water_floor, 0.0), 0.0, water_level)


## For obstacles that want to hit explicitly (the impulse goes through the physics engine,
## the stumble is then detected from the resulting velocity change like any other hit).
func apply_hit(impulse: Vector3) -> void:
	apply_central_impulse(impulse)


## Olympic-realistic running for the stadium race (call before the body enters the tree):
## top sprint 10.2 m/s (+1.6 boost = 11.8, just under the human record of ~12.4 m/s), a
## power-limited start (peak 9.5 m/s^2, ~10 m/s after ~3 s like an elite sprinter) and a
## hurdler's flight instead of the arcade jump: the hips rise only ~0.38 m (elite hurdlers
## raise the centre of mass 0.3-0.45 m) for ~0.47 s, and the legs fold over the barrier
## (leg_tuck), which is what really clears it.
func apply_athletics_profile() -> void:
	athletics = true
	sprint_speed = 10.2
	leg_strength = 9.5
	drive_power = 18.0
	boost_extra_speed = 1.6
	boost_kick = 1.2
	jump_height = 0.38
	gravity_mult = 1.35


## time from take-off to the top of the jump (the AI times its take-off with it)
func jump_apex_time() -> float:
	var g := float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.81)) * gravity_mult
	return sqrt(2.0 * _jump_rise() / g)


func _jump_rise() -> float:
	if athletics:
		return maxf(jump_height, next_barrier_height + 0.14 - TUCK_MAX)
	return jump_height


## Fire one boost charge. Returns false if the meter has less than one segment.
func use_boost() -> bool:
	var seg := 1.0 / boost_segments
	if boost_meter < seg - 0.001 or not controls_enabled or state == State.STUMBLING:
		return false
	boost_meter -= seg
	boost(facing, boost_kick, 0.0, boost_time)
	_speed_bonus = maxf(_speed_bonus, boost_extra_speed)
	_bonus_decay = _speed_bonus / boost_time
	boost_fired.emit()
	return true


## Obstacles / race events reward the runner (clean obstacle pass, perfect start...).
func add_boost(amount: float) -> void:
	var seg := 1.0 / boost_segments
	var before := int(boost_meter / seg + 0.001)
	boost_meter = clampf(boost_meter + amount, 0.0, 1.0)
	if int(boost_meter / seg + 0.001) > before:
		boost_gained.emit(boost_meter)


func boost_charges() -> int:
	return int(boost_meter * boost_segments + 0.001)


## the speed the legs aim for right now (before the input length)
func target_speed() -> float:
	var v := sprint_speed if sprinting else run_speed
	if winded:
		v *= winded_speed_mult
	return v + _speed_bonus


func get_state_name() -> String:
	return State.keys()[state]


func current_height() -> float:
	return _shape.height


# ---- physics ------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	_jump_buffer = maxf(_jump_buffer - delta, 0.0)
	_slide_buffer = maxf(_slide_buffer - delta, 0.0)
	_jump_lock = maxf(_jump_lock - delta, 0.0)
	_stumble_cooldown = maxf(_stumble_cooldown - delta, 0.0)
	if global_position.y < kill_y:
		respawn()
	if not controls_enabled:
		input_move = Vector3.ZERO
		input_sprint = false
		_jump_buffer = 0.0
		_slide_buffer = 0.0
	_update_energy(delta)


func _update_energy(delta: float) -> void:
	if not stamina_enabled:
		sprinting = input_sprint
		return
	var moving := input_move.length() > 0.2 and planar_speed > 1.0
	sprinting = input_sprint and not winded and stamina > 0.0 and controls_enabled
	if sprinting and moving:
		stamina -= sprint_drain * (1.0 - 0.3 * draft) * delta
		if stamina <= 0.0:
			stamina = 0.0
			winded = true
			sprinting = false
			exhausted.emit()
	else:
		var easing_off := input_move.length() < 0.85 or not moving
		stamina += (jog_regen if easing_off else run_regen) * delta
	stamina = minf(stamina, 1.0)
	if winded and stamina >= winded_until:
		winded = false
	if controls_enabled and moving:
		add_boost((passive_boost_gain + draft_boost_gain * draft) * delta)


func _integrate_forces(s: PhysicsDirectBodyState3D) -> void:
	var dt := s.step
	if _pending_respawn:
		_do_respawn(s)
		return
	if _pending_transform != null:
		var xf: Transform3D = _pending_transform
		_pending_transform = null
		s.transform = xf
		s.linear_velocity = Vector3.ZERO
		_has_expected = false
		return

	var v := s.linear_velocity
	var gravity_vec := s.total_gravity   # already includes gravity_scale

	_update_ground(s)

	# ---- impact detection: velocity change the controller did not cause = collision
	if _has_expected:
		v += _detect_impact(v - _expected_velocity)   # returns the knockback fling (if any)

	# ---- boosts (speed pads, booster ramps)
	if _pending_boost != Vector3.ZERO:
		v += _pending_boost
		_pending_boost = Vector3.ZERO
		if v.y > 2.0:
			is_grounded = false
			_jump_lock = 0.2
	_speed_bonus = maxf(_speed_bonus - _bonus_decay * dt, 0.0)

	# ---- timers that depend on ground state
	if is_grounded:
		_coyote = coyote_time
		air_time = 0.0
		_jumping = false
	else:
		_coyote = maxf(_coyote - dt, 0.0)
		air_time += dt
	# hurdler's leg fold: grows with the rise, gone again by touchdown (the capsule must be
	# back at the feet before they reach the ground)
	var tuck := 0.0
	if athletics and _jumping and not is_grounded and state != State.SLIDING:
		tuck = clampf((s.transform.origin.y - _takeoff_y) * TUCK_RATE, 0.0, TUCK_MAX)
	if absf(tuck - leg_tuck) > 0.004 or (tuck == 0.0 and leg_tuck > 0.0):
		if tuck > 0.0:
			_set_tuck(tuck)
		elif state != State.SLIDING:
			_set_height(standing_height)

	if _stumble_timer > 0.0:
		_stumble_timer -= dt

	# ---- trip (legs caught): lose part of the stride's speed and stumble
	if _pending_trip > 0.0:
		var k := _pending_trip
		_pending_trip = 0.0
		if _stumble_cooldown <= 0.0:
			if state == State.SLIDING:
				_end_slide()
			var vh := Vector3(v.x, 0, v.z) - Vector3(ground_velocity.x, 0, ground_velocity.z)
			v -= vh * lerpf(0.2, 0.55, k)
			_stumble_timer = stumble_time * lerpf(0.6, 1.3, k)
			_stumble_cooldown = _stumble_timer + 0.3
			state = State.STUMBLING
			stumble_count += 1
			last_impact_strength = k
			impacted.emit(k, -vh.normalized() if vh.length() > 0.1 else Vector3.BACK)
			stumbled.emit(k)

	# ---- slide bookkeeping
	if state == State.SLIDING:
		_slide_timer -= dt
		var want_stand := _slide_timer <= 0.0 or planar_speed < crawl_speed * 0.9 or (not is_grounded and air_time > 0.25)
		if _ducking:
			want_stand = _slide_timer <= 0.0
		if want_stand and _has_headroom(s):
			_end_slide()

	# ---- slide start (requested by the controller)
	if _slide_buffer > 0.0 and is_grounded and state == State.GROUNDED and planar_speed >= slide_min_speed:
		_slide_buffer = 0.0
		_start_slide()
		v += facing * slide_boost
	elif _slide_buffer > 0.0 and is_grounded and state == State.GROUNDED and controls_enabled:
		# too slow to slide (stopped in front of a banner): duck and crawl under it
		_slide_buffer = 0.0
		_start_slide()
		_ducking = true
		_slide_timer = duck_time

	# ---- state
	if state != State.SLIDING:
		if _stumble_timer > 0.0:
			state = State.STUMBLING
		elif is_grounded:
			state = State.GROUNDED
		else:
			state = State.AIRBORNE

	# ---- jump (buffered + coyote)
	if _jump_buffer > 0.0 and (is_grounded or _coyote > 0.0) and state != State.STUMBLING and _has_headroom(s):
		if state == State.SLIDING:
			_end_slide()
		var v_up := sqrt(2.0 * _g * _jump_rise())
		v.y = ground_velocity.y + v_up      # inherit the platform's vertical speed
		_takeoff_y = s.transform.origin.y
		_jump_buffer = 0.0
		_coyote = 0.0
		_jump_lock = 0.15
		_jumping = true
		if stamina_enabled:
			stamina = maxf(stamina - jump_cost, 0.0)
		is_grounded = false
		state = State.AIRBORNE
		jumped.emit()

	# ---- locomotion acceleration
	var a := Vector3.ZERO
	if is_grounded and _jump_lock <= 0.0:
		a = _ground_accel(v, gravity_vec, dt)
	else:
		a = _air_accel(v)
		if _jumping and not input_jump_held and v.y > 0.0 and not athletics:   # a hurdle stride is a fixed technique
			a.y -= short_hop_gravity * _g    # variable jump height

	# quadratic air drag (always)
	var v_air := v - (ground_velocity if is_grounded else Vector3.ZERO)
	a -= v_air * v_air.length() * drag_coefficient * (1.0 - draft_drag_cut * draft)
	# water: quadratic drag on the submerged part of the legs
	var wet := wet_depth()
	if wet > 0.0:
		var vh := Vector3(v.x, 0, v.z)
		a -= vh * vh.length() * water_drag * wet

	v += a * dt
	s.linear_velocity = v

	# remember what the velocity *should* be next step without any collision
	_expected_velocity = v + gravity_vec * dt
	_has_expected = true

	var pv := Vector3(v.x, 0, v.z) - Vector3(ground_velocity.x, 0, ground_velocity.z)
	planar_speed = pv.length()
	if pv.length() > 0.5 and state != State.STUMBLING:
		facing = pv.normalized()
	elif input_move.length() > 0.2:
		facing = Vector3(input_move.x, 0, input_move.z).normalized()


func _ground_accel(v: Vector3, gravity_vec: Vector3, _dt: float) -> Vector3:
	var n := ground_normal
	var v_rel := v - ground_velocity
	var v_plane := v_rel - n * v_rel.dot(n)
	var g_tangent := gravity_vec - n * gravity_vec.dot(n)
	# Coulomb friction budget: mu * normal acceleration
	var mu := ground_friction
	var grip := mu * _g * clampf(n.y, 0.0, 1.0)

	var desired := Vector3.ZERO
	var cap := grip
	match state:
		State.SLIDING:
			# no leg drive: only kinetic friction slows us down, small steering
			# (gravity along a slope is NOT cancelled: you speed up sliding downhill)
			cap = grip * slide_friction_mult
			var dir := _project_on_plane(input_move, n)
			var vdir := v_plane.normalized()
			var steer := dir - vdir * dir.dot(vdir)
			var friction_a := -vdir * minf(cap, v_plane.length() / maxf(_dt, 1e-4))
			var a_slide := friction_a + steer * slide_steer_accel
			# stuck under a low obstacle -> crawl
			if planar_speed < crawl_speed and dir.length() > 0.1:
				a_slide += (dir * crawl_speed - v_plane) * accel_response
			return a_slide
		State.STUMBLING:
			desired = Vector3.ZERO
			cap = minf(grip, leg_strength) * 0.5
		_:
			desired = _project_on_plane(input_move, n) * target_speed()
			cap = minf(grip, leg_strength)
			if athletics and not controls_enabled and not on_marks:
				cap = minf(cap, FINISH_BRAKE)
			if water_level > 0.0:
				cap *= 1.0 - water_grip_loss * clampf(wet_depth() / 0.7, 0.0, 1.0)

	# acceleration we want, plus cancelling gravity along the slope (static friction)
	var a := (desired - v_plane) * accel_response - g_tangent
	if drive_power > 0.0 and state == State.GROUNDED:
		# leg drive is power-limited: the faster you already run, the less you can add
		var sp := v_plane.length()
		if sp > 0.5:
			var fwd := v_plane / sp
			var af := a.dot(fwd)
			var lim := drive_power / sp
			if af > lim:
				a -= fwd * (af - lim)
	if a.length() > cap:
		a = a.normalized() * cap
	return a


func _air_accel(v: Vector3) -> Vector3:
	if state == State.STUMBLING or input_move.length() < 0.05:
		return Vector3.ZERO          # momentum is preserved in the air
	var v_h := Vector3(v.x, 0, v.z)
	var target := target_speed()
	var dir := Vector3(input_move.x, 0, input_move.z)
	var desired := dir * target
	if v_h.length() > target:
		desired = dir.normalized() * v_h.length()   # steer only, never brake a launch
	var a := (desired - v_h) * accel_response
	if a.length() > air_accel:
		a = a.normalized() * air_accel
	return a


func _project_on_plane(dir: Vector3, n: Vector3) -> Vector3:
	var d := Vector3(dir.x, 0, dir.z)
	var l := d.length()
	if l < 0.001:
		return Vector3.ZERO
	var p := d - n * d.dot(n)
	return p.normalized() * minf(l, 1.0)


# ---- ground probe -------------------------------------------------------------------

func _update_ground(s: PhysicsDirectBodyState3D) -> void:
	var was_grounded := is_grounded
	var space := s.get_space_state()
	var start := s.transform.origin + Vector3(0, radius + 0.05, 0)
	var probe_len := 0.3
	_probe.transform = Transform3D(Basis(), start)
	_probe.motion = Vector3(0, -probe_len, 0)
	var r := space.cast_motion(_probe)
	var grounded := false
	if r.size() == 2 and r[1] < 1.0:
		_probe.transform = Transform3D(Basis(), start + _probe.motion * r[1])
		_probe.motion = Vector3.ZERO
		var info := space.get_rest_info(_probe)
		if not info.is_empty():
			var n: Vector3 = info.normal
			var gap := probe_len * r[0] - 0.05
			var col := instance_from_id(info.collider_id)
			var gvel: Vector3 = info.get("linear_velocity", Vector3.ZERO)
			if col and col.has_method("get_surface_velocity"):
				gvel = col.get_surface_velocity(info.point)
			var rising := s.linear_velocity.y - gvel.y
			if n.y >= cos(deg_to_rad(max_ground_angle)) and gap < 0.12 and _jump_lock <= 0.0 and rising < 3.0:
				grounded = true
				ground_normal = n
				ground_collider = col
				ground_velocity = gvel
				ground_friction = _friction_of(col)
				ground_surface = col.get_meta(&"surface", &"normal") if col else &"normal"
	if not grounded:
		ground_normal = Vector3.UP
		ground_collider = null
		ground_velocity = Vector3.ZERO
	is_grounded = grounded
	if grounded and not was_grounded and air_time > 0.05:
		landed.emit(-_expected_velocity.y if _has_expected else 0.0)


func _friction_of(col: Object) -> float:
	if col is StaticBody3D or col is RigidBody3D:
		var pm: PhysicsMaterial = col.physics_material_override
		if pm:
			return pm.friction
	return 1.0


func _has_headroom(s: PhysicsDirectBodyState3D) -> bool:
	if _shape.height >= standing_height - 0.01:
		return true
	_head_query.transform = Transform3D(Basis(), s.transform.origin + Vector3(0, standing_height - radius, 0))
	return s.get_space_state().intersect_shape(_head_query, 1).is_empty()


# ---- slide / stumble ----------------------------------------------------------------

func _start_slide() -> void:
	state = State.SLIDING
	_slide_timer = slide_duration
	_set_height(sliding_height)
	slide_started.emit()


func _end_slide() -> void:
	_ducking = false
	_set_height(standing_height)
	state = State.GROUNDED if is_grounded else State.AIRBORNE
	slide_ended.emit()


## dv = velocity change this step that our own controller did not cause, i.e. what
## collisions did to us. Returns the extra knockback velocity to add (zero if none).
func _detect_impact(dv: Vector3) -> Vector3:
	# Landing, slope changes and ceiling bumps act along a surface normal / vertically:
	# they are not "hits". Keep only the tangential (grounded) or horizontal (airborne) part.
	# A mostly-upward change means we ran onto a walkable surface (ramp foot, step edge)
	# whose normal the ground probe has not seen yet: redirection, not a hit.
	if dv.length() > 0.1 and dv.normalized().y > 0.45:
		return Vector3.ZERO
	var dv_t: Vector3
	if is_grounded:
		dv_t = dv - ground_normal * dv.dot(ground_normal)
	else:
		dv_t = Vector3(dv.x, 0.0, dv.z)
	var mag := dv_t.length()
	if mag < impact_min_dv:
		return Vector3.ZERO
	var strength := clampf((mag - impact_min_dv) / 10.0, 0.0, 1.0)
	last_impact_strength = strength
	impacted.emit(strength, dv_t.normalized())
	if mag >= stumble_dv and _stumble_cooldown <= 0.0:
		if state == State.SLIDING:
			_end_slide()
		_stumble_timer = stumble_time * lerpf(0.7, 1.6, strength)
		_stumble_cooldown = _stumble_timer + 0.3
		state = State.STUMBLING
		stumble_count += 1
		# fling: amplify the hit along its direction and pop the runner up a bit
		var fling := dv_t.normalized() * mag * knockback_mult + Vector3.UP * lerpf(1.0, 4.0, strength)
		stumbled.emit(strength)
		return fling
	return Vector3.ZERO


func _do_respawn(s: PhysicsDirectBodyState3D) -> void:
	_pending_respawn = false
	s.transform = respawn_transform
	s.linear_velocity = Vector3.ZERO
	_has_expected = false
	_stumble_timer = 0.0
	_jump_buffer = 0.0
	if state == State.SLIDING:
		_set_height(standing_height)
	state = State.AIRBORNE
	respawned.emit()
