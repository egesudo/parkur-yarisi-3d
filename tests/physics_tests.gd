extends SceneTree
## Headless physics tests for the runner controller.
## Run:  godot --headless --fixed-fps 120 -s res://tests/physics_tests.gd   (see run_tests.ps1)

const RUNNER_SCENE := preload("res://scenes/runner/runner.tscn")

var _failures := 0
var _passes := 0
var _world: Node3D


func _initialize() -> void:
	_run_all.call_deferred()


func _run_all() -> void:
	print("\n=== Parkur Yarisi physics tests (engine: %s) ===" % ProjectSettings.get_setting("physics/3d/physics_engine"))
	await _test_acceleration()
	await _test_friction_stopping()
	await _test_jump_height()
	await _test_coyote_time()
	await _test_jump_buffer()
	await _test_slide_under_bar()
	await _test_hit_causes_stumble()
	await _test_pushes_light_crate()
	print("=== %d passed, %d failed ===" % [_passes, _failures])
	quit(1 if _failures > 0 else 0)


# ------------------------------------------------------------------ helpers

func _new_world() -> void:
	if _world:
		_world.queue_free()
		await process_frame
	_world = Node3D.new()
	root.add_child(_world)


func _box(size: Vector3, pos: Vector3, friction := 1.0) -> StaticBody3D:
	var b := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = size
	cs.shape = sh
	b.add_child(cs)
	var pm := PhysicsMaterial.new()
	pm.friction = friction
	b.physics_material_override = pm
	b.position = pos
	_world.add_child(b)
	return b


func _floor(friction := 1.0, z_len := 400.0) -> StaticBody3D:
	return _box(Vector3(60, 1, z_len), Vector3(0, -0.5, z_len * 0.5 - 20), friction)


func _runner(pos: Vector3) -> RunnerBody:
	var r: RunnerBody = RUNNER_SCENE.instantiate()
	r.position = pos
	_world.add_child(r)
	return r


func _step(n: int) -> void:
	for i in n:
		await physics_frame


func _secs(t: float) -> int:
	return int(round(t * Engine.physics_ticks_per_second))


func _check(name: String, ok: bool, detail: String) -> void:
	if ok:
		_passes += 1
		print("  PASS  %s  (%s)" % [name, detail])
	else:
		_failures += 1
		print("  FAIL  %s  (%s)" % [name, detail])


# ------------------------------------------------------------------ tests

func _test_acceleration() -> void:
	await _new_world()
	_floor()
	var r := _runner(Vector3(0, 0.02, 0))
	await _step(_secs(0.3))
	r.input_move = Vector3(0, 0, 1)
	await _step(_secs(0.1))
	var v_early := r.planar_speed
	await _step(_secs(1.5))
	var v_late := r.planar_speed
	_check("acceleration is gradual (not instant)", v_early < r.run_speed * 0.7, "%.2f m/s after 0.1 s" % v_early)
	_check("reaches run speed", absf(v_late - r.run_speed) < 0.4, "%.2f m/s after 1.6 s, target %.1f" % [v_late, r.run_speed])
	r.input_sprint = true
	await _step(_secs(1.5))
	_check("sprint is faster", r.planar_speed > r.run_speed + 2.0, "%.2f m/s" % r.planar_speed)


func _stop_distance(friction: float) -> float:
	await _new_world()
	_floor(friction)
	var r := _runner(Vector3(0, 0.02, 0))
	await _step(_secs(0.3))
	# run up to full speed with the legs (slow on ice), then let go
	r.input_move = Vector3(0, 0, 1)
	var guard := 0
	while r.planar_speed < r.run_speed * 0.97 and guard < _secs(15.0):
		await physics_frame
		guard += 1
	var z0 := r.global_position.z
	r.input_move = Vector3.ZERO
	var t := 0
	while r.planar_speed > 0.05 and t < _secs(15.0):
		await physics_frame
		t += 1
	return r.global_position.z - z0


func _test_friction_stopping() -> void:
	var d_normal := await _stop_distance(1.0)
	var d_ice := await _stop_distance(0.06)
	# Coulomb: d = v^2 / (2 mu g)  -> ice should slide roughly 1/0.06 ~ 16x further
	_check("stops quickly on normal ground", d_normal < 3.0, "%.2f m" % d_normal)
	_check("slides much further on ice", d_ice > d_normal * 8.0, "ice %.2f m vs normal %.2f m" % [d_ice, d_normal])


func _test_jump_height() -> void:
	await _new_world()
	_floor()
	var r := _runner(Vector3(0, 0.02, 0))
	await _step(_secs(0.4))
	var y0 := r.global_position.y
	r.input_jump_held = true
	r.request_jump()
	var peak := y0
	for i in _secs(1.2):
		await physics_frame
		peak = maxf(peak, r.global_position.y)
	var h := peak - y0
	_check("jump height matches design", absf(h - r.jump_height) < 0.2, "%.2f m, target %.2f m" % [h, r.jump_height])


func _test_coyote_time() -> void:
	# platform ends at z = 5; run off it and press jump shortly after leaving
	for delay in [0.06, 0.3]:
		await _new_world()
		_box(Vector3(10, 1, 10), Vector3(0, -0.5, 0))
		_box(Vector3(10, 1, 40), Vector3(0, -6.5, 20))   # catch floor far below
		var r := _runner(Vector3(0, 0.02, -3))
		await _step(_secs(0.3))
		r.input_move = Vector3(0, 0, 1)
		var guard := 0
		while r.is_grounded and guard < _secs(5):
			await physics_frame
			guard += 1
		await _step(_secs(delay))
		r.request_jump()
		await _step(2)
		var jumped := r.linear_velocity.y > 2.0
		if delay < 0.1:
			_check("coyote time: jump %.2f s after leaving ledge works" % delay, jumped, "vy=%.2f" % r.linear_velocity.y)
		else:
			_check("coyote time: jump %.2f s after leaving ledge is refused" % delay, not jumped, "vy=%.2f" % r.linear_velocity.y)


func _test_jump_buffer() -> void:
	await _new_world()
	_floor()
	var r := _runner(Vector3(0, 3.0, 0))      # falling
	var guard := 0
	# press jump while still in the air, ~0.1 s before touching down
	while r.global_position.y > 0.5 and guard < _secs(3):
		await physics_frame
		guard += 1
	r.input_jump_held = true
	r.request_jump()
	var max_vy := -100.0
	for i in _secs(0.4):
		await physics_frame
		max_vy = maxf(max_vy, r.linear_velocity.y)
	_check("jump buffer: early press jumps on landing", max_vy > 4.0, "max vy after landing %.2f" % max_vy)


func _bar_passes(slide: bool) -> bool:
	await _new_world()
	_floor()
	_box(Vector3(6, 0.4, 0.3), Vector3(0, 1.4, 6))    # underside at 1.2 m
	var r := _runner(Vector3(0, 0.02, 0))
	await _step(_secs(0.3))
	r.input_move = Vector3(0, 0, 1)
	r.input_sprint = true
	var requested := false
	for i in _secs(3.0):
		await physics_frame
		if slide and not requested and r.global_position.z > 3.0:
			r.request_slide()
			requested = true
	return r.global_position.z > 7.0


func _test_slide_under_bar() -> void:
	var standing := await _bar_passes(false)
	var sliding := await _bar_passes(true)
	_check("standing runner is blocked by low bar", not standing, "passed=%s" % standing)
	_check("sliding runner passes under low bar", sliding, "passed=%s" % sliding)
	# stopped against the bar (too slow to slide): asking for a slide ducks and crawls under
	await _new_world()
	_floor()
	_box(Vector3(6, 0.4, 0.3), Vector3(0, 1.4, 6))
	var r := _runner(Vector3(0, 0.02, 0))
	await _step(_secs(0.3))
	r.input_move = Vector3(0, 0, 1)
	for i in _secs(2.5):
		await physics_frame
	var guard := 0
	while not (r.state == RunnerBody.State.GROUNDED and r.planar_speed < r.slide_min_speed - 1.0) and guard < 600:
		await physics_frame
		guard += 1
	var stopped_z := r.global_position.z
	var stopped_v := r.planar_speed
	r.request_slide()
	for i in _secs(2.0):
		await physics_frame
	_check("stopped runner ducks under the bar", stopped_z < 6.0 and stopped_v < r.slide_min_speed and r.global_position.z > 6.6,
		"stopped at z %.1f (%.1f m/s) -> z %.1f" % [stopped_z, stopped_v, r.global_position.z])


func _test_hit_causes_stumble() -> void:
	await _new_world()
	_floor()
	var r := _runner(Vector3(0, 0.02, 0))
	await _step(_secs(0.3))
	var got := [false, 0.0]
	r.stumbled.connect(func(s): got[0] = true; got[1] = s)
	var ball := RigidBody3D.new()
	var cs := CollisionShape3D.new()
	var sh := SphereShape3D.new()
	sh.radius = 0.5
	cs.shape = sh
	ball.add_child(cs)
	ball.mass = 90.0
	ball.gravity_scale = 0.0
	ball.position = Vector3(-4, 1.0, 0)
	_world.add_child(ball)
	ball.linear_velocity = Vector3(14, 0, 0)
	await _step(_secs(1.0))
	_check("heavy hit makes the runner stumble", got[0], "strength %.2f, runner vx after hit %.2f" % [got[1], r.linear_velocity.x])


func _test_pushes_light_crate() -> void:
	await _new_world()
	_floor()
	var crate := RigidBody3D.new()
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = Vector3.ONE
	cs.shape = sh
	crate.add_child(cs)
	crate.mass = 15.0
	crate.collision_layer = Layers.OBSTACLE
	crate.collision_mask = Layers.OBSTACLE_MASK
	crate.position = Vector3(0, 0.5, 4)
	_world.add_child(crate)
	var r := _runner(Vector3(0, 0.02, 0))
	await _step(_secs(0.3))
	r.input_move = Vector3(0, 0, 1)
	await _step(_secs(2.0))
	_check("runner momentum pushes a light crate", crate.global_position.z > 6.0, "crate z %.2f" % crate.global_position.z)
