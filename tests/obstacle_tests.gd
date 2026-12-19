extends SceneTree
## Physics checks for the stadium race obstacles (headless, each case in a fresh mini world:
## flat ground + one obstacle + one runner on +Z).
## Run: godot --headless --path . --fixed-fps 120 -s res://tests/obstacle_tests.gd

const RUNNER := preload("res://scenes/runner/runner.tscn")

var _pass := 0
var _fail := 0
var world: Node3D


func _initialize() -> void:
	_go.call_deferred()


func _check(name: String, ok: bool, detail := "") -> void:
	if ok:
		_pass += 1
	else:
		_fail += 1
	print("  %s  %s  (%s)" % ["PASS" if ok else "FAIL", name, detail])


func _wait(seconds: float) -> void:
	var t := 0.0
	while t < seconds:
		await physics_frame
		t += 1.0 / Engine.physics_ticks_per_second


func _new_world() -> void:
	if world:
		world.queue_free()
		await physics_frame
	world = Node3D.new()
	root.add_child(world)
	var g := StaticBody3D.new()
	g.collision_layer = Layers.WORLD
	g.physics_material_override = SurfaceLibrary.get_material(&"normal")
	var cs := CollisionShape3D.new()
	var b := BoxShape3D.new()
	b.size = Vector3(200, 2, 200)
	cs.shape = b
	cs.position.y = -1.0
	g.add_child(cs)
	world.add_child(g)


func _runner(z: float, athletics := false) -> RunnerBody:
	var r: RunnerBody = RUNNER.instantiate()
	r.position = Vector3(0, 0.05, z)
	r.facing = Vector3.BACK
	r.stamina_enabled = false
	if athletics:
		r.apply_athletics_profile()
	world.add_child(r)
	return r


## run straight along +Z; call `at(r)` every step until it returns true or time runs out
func _run(r: RunnerBody, seconds: float, at := Callable()) -> void:
	var t := 0.0
	var done := false
	while t < seconds:
		r.input_move = Vector3(0, 0, 1)
		r.input_jump_held = true
		if not done and at.is_valid() and at.call(r):
			done = true
		await physics_frame
		t += 1.0 / Engine.physics_ticks_per_second


func _go() -> void:
	print("=== obstacle physics tests ===")
	# ---------------------------------------------------------------- hurdle: toppling force
	await _new_world()
	var h := TrackHurdle.new()
	world.add_child(h)
	await _wait(0.5)
	h.sleeping = false
	h.add_constant_force(Vector3(0, 0, 30.0), Vector3(0, TrackHurdle.BAR_HEIGHT, 0))
	await _wait(2.0)
	_check("hurdle stands against 30 N at the bar", h.is_upright(), "up.y %.2f" % h.global_basis.y.y)
	h.constant_force = Vector3.ZERO
	h.constant_torque = Vector3.ZERO
	h.sleeping = false
	h.add_constant_force(Vector3(0, 0, 55.0), Vector3(0, TrackHurdle.BAR_HEIGHT, 0))
	await _wait(2.0)
	_check("hurdle topples forward under 55 N", not h.is_upright() and h.global_basis.y.z > 0.3, "up %s" % str(h.global_basis.y.snapped(Vector3.ONE * 0.01)))

	# ---------------------------------------------------------------- hurdle: run into it
	await _new_world()
	h = TrackHurdle.new()
	world.add_child(h)
	var r := _runner(-14.0)
	var fell := [false]             # about one in ten tumbles a full turn and lands on its feet again
	await _run(r, 3.5, func(_rr: RunnerBody):
		fell[0] = fell[0] or not h.is_upright()
		return fell[0])
	_check("running into a hurdle knocks it over", fell[0], "up.y %.2f" % h.global_basis.y.y)
	_check("...and trips the runner", r.stumble_count >= 1 and h.touched_by(r), "stumbles %d" % r.stumble_count)

	# ---------------------------------------------------------------- hurdle: clean jump
	await _new_world()
	h = TrackHurdle.new()
	world.add_child(h)
	r = _runner(-14.0)
	await _run(r, 3.5, func(rr: RunnerBody):
		if rr.global_position.z > -(0.42 * rr.planar_speed + 0.3):
			rr.request_jump()
			return true
		return false)
	_check("timed jump clears the hurdle", h.is_upright() and not h.touched_by(r) and r.stumble_count == 0 and r.global_position.z > 3.0,
		"z %.1f, touched %s" % [r.global_position.z, h.touched_by(r)])

	# ---------------------------------------------------------------- steeple barrier
	await _new_world()
	var sb := SteepleBarrier.new()
	world.add_child(sb)
	r = _runner(-14.0)
	await _run(r, 3.5)
	_check("steeple barrier blocks a runner who does not jump", r.global_position.z < 0.0 and r.stumble_count >= 1,
		"z %.2f, stumbles %d" % [r.global_position.z, r.stumble_count])
	await _new_world()
	sb = SteepleBarrier.new()
	world.add_child(sb)
	r = _runner(-14.0)
	await _run(r, 3.5, func(rr: RunnerBody):
		if rr.global_position.z > -(0.42 * rr.planar_speed + 0.3):
			rr.request_jump()
			return true
		return false)
	_check("timed jump clears the barrier", r.global_position.z > 3.0 and r.stumble_count == 0, "z %.1f" % r.global_position.z)

	# ---------------------------------------------------------------- stadium (athletics profile)
	await _new_world()
	r = _runner(-60.0, true)
	var t10 := -1.0
	var top := 0.0
	var tt := 0.0
	while tt < 7.0:
		r.input_move = Vector3(0, 0, 1)
		r.input_sprint = true
		await physics_frame
		tt += 1.0 / Engine.physics_ticks_per_second
		top = maxf(top, r.planar_speed)
		if t10 < 0.0 and r.planar_speed >= 9.7:
			t10 = tt
	_check("athletics: sprint start like an elite sprinter (9.7 m/s after 2.3-4.5 s)", t10 > 2.3 and t10 < 4.5, "%.2f s" % t10)
	_check("athletics: top sprint under the human record", top > 9.9 and top < 10.6, "%.2f m/s" % top)
	r.add_boost(1.0)
	r.use_boost()
	var top_b := 0.0
	tt = 0.0
	while tt < 2.5:
		r.input_move = Vector3(0, 0, 1)
		r.input_sprint = true
		await physics_frame
		tt += 1.0 / Engine.physics_ticks_per_second
		top_b = maxf(top_b, r.planar_speed)
	_check("athletics: boosted speed stays below 12.4 m/s", top_b > 10.6 and top_b < 12.4, "%.2f m/s" % top_b)
	for kind in ["hurdle", "barrier"]:
		await _new_world()
		var ob: Node3D = TrackHurdle.new() if kind == "hurdle" else SteepleBarrier.new()
		world.add_child(ob)
		r = _runner(-14.0, true)
		r.next_barrier_height = SteepleBarrier.HEIGHT if kind == "barrier" else TrackHurdle.BAR_HEIGHT
		var peak := [0.0]
		await _run(r, 3.5, func(rr: RunnerBody):
			peak[0] = maxf(peak[0], rr.global_position.y)
			# the stadium AI's take-off rule
			if rr.global_position.z > -(rr.planar_speed * rr.jump_apex_time() + 0.25):
				rr.request_jump()
				return true
			return false)
		var clean: bool = r.global_position.z > 3.0 and r.stumble_count == 0
		if kind == "hurdle":
			clean = clean and (ob as TrackHurdle).is_upright() and not (ob as TrackHurdle).touched_by(r)
		_check("athletics: hurdler's jump clears the %s" % kind, clean, "z %.1f, stumbles %d" % [r.global_position.z, r.stumble_count])
	await _new_world()
	r = _runner(-14.0, true)
	var apex := 0.0
	r.input_jump_held = true
	r.request_jump()
	tt = 0.0
	while tt < 1.5:
		r.input_jump_held = true
		await physics_frame
		tt += 1.0 / Engine.physics_ticks_per_second
		apex = maxf(apex, r.global_position.y)
	_check("athletics: hips rise ~0.4 m like a hurdler (legs fold over the bar)", absf(apex - 0.40) < 0.08, "%.2f m" % apex)

	# ---------------------------------------------------------------- water pit
	var speeds := []
	for with_water in [false, true]:
		await _new_world()
		if with_water:
			var pit := WaterPit.new()
			world.add_child(pit)
		r = _runner(-14.0)
		var lo := [INF]            # (lambdas capture locals by value: share through an array)
		await _run(r, 3.0, func(rr: RunnerBody):
			if rr.global_position.z > 0.0 and rr.global_position.z < WaterPit.LENGTH:
				lo[0] = minf(lo[0], rr.planar_speed)
			return false)
		speeds.append(lo[0])
	_check("water pit slows a runner wading through", speeds[1] < speeds[0] * 0.75, "dry %.2f -> wet %.2f m/s" % speeds)
	# deep landing vs far landing: the same jump from closer / further costs different speed
	var lost := []
	for takeoff in [-2.2, -0.2]:
		await _new_world()
		world.add_child(WaterPit.new())
		r = _runner(-14.0)
		var m := [0.0, INF]        # speed at take-off, lowest speed in / just after the pit
		await _run(r, 3.0, func(rr: RunnerBody):
			if rr.global_position.z > takeoff and m[0] == 0.0:
				m[0] = rr.planar_speed
				rr.request_jump()
			if rr.global_position.z > 0.0 and rr.global_position.z < WaterPit.LENGTH + 0.5 and m[0] > 0.0:
				m[1] = minf(m[1], rr.planar_speed)
			return false)
		lost.append(m[0] - m[1])
	_check("a long jump over the deep end loses less speed", lost[0] < lost[1], "early take-off loses %.2f, late %.2f m/s" % lost)

	# ---------------------------------------------------------------- banner gate
	await _new_world()
	var g := BannerGate.new()
	g.span = 3.0
	g.banner_width = 3.0
	world.add_child(g)
	r = _runner(-14.0)
	await _run(r, 3.0)
	_check("banner stops a standing runner", r.global_position.z < 0.0 and r.stumble_count >= 1,
		"z %.2f, stumbles %d" % [r.global_position.z, r.stumble_count])
	await _new_world()
	g = BannerGate.new()
	g.span = 3.0
	g.banner_width = 3.0
	world.add_child(g)
	r = _runner(-14.0)
	await _run(r, 3.0, func(rr: RunnerBody):
		if rr.global_position.z > -2.6:
			rr.request_slide()
			return true
		return false)
	_check("sliding runner passes under the banner", r.global_position.z > 2.0 and r.stumble_count == 0, "z %.1f" % r.global_position.z)
	await _new_world()
	g = BannerGate.new()
	g.span = 6.0
	g.banner_width = 3.0
	g.travel = 3.0
	world.add_child(g)
	var x0 := g.banner.global_position.x
	await _wait(0.8)
	_check("sliding banner moves along its rail", absf(g.banner.global_position.x - x0) > 0.8, "moved %.2f m" % absf(g.banner.global_position.x - x0))

	# ---------------------------------------------------------------- medicine ball
	await _new_world()
	var ball := MedicineBall.new()
	world.add_child(ball)
	ball.global_position = Vector3(0, MedicineBall.RADIUS + 0.01, 0)
	ball.linear_velocity = Vector3(5, 0, 0)
	ball.angular_velocity = Vector3.UP.cross(ball.linear_velocity) / MedicineBall.RADIUS
	await _wait(2.0)
	var dist := ball.global_position.x
	var vend := ball.linear_velocity.length()
	_check("medicine ball rolls on and slows gradually", dist > 6.0 and vend < 4.9 and vend > 1.0, "%.1f m in 2 s, %.2f m/s" % [dist, vend])
	await _new_world()
	r = _runner(0.0)
	await _wait(0.4)
	ball = MedicineBall.new()
	world.add_child(ball)
	ball.global_position = Vector3(-4, MedicineBall.RADIUS + 0.01, 0)
	ball.linear_velocity = Vector3(6, 0, 0)
	ball.angular_velocity = Vector3.UP.cross(ball.linear_velocity) / MedicineBall.RADIUS
	await _wait(1.5)          # a runner standing on the line: the ball comes at the feet
	_check("ball rolling into the feet trips the runner", r.stumble_count >= 1, "stumbles %d" % r.stumble_count)

	# ---------------------------------------------------------------- ball chute balance
	# the chute sits 2.2 m inside the kerb; lane 4 ends 2.2 + 4 * 1.22 = 7.1 m from it
	var bl := BallLauncher.new()
	var reach := {}
	for sp in [bl.short_speed.x, bl.short_speed.y, bl.long_speed.x]:
		await _new_world()
		ball = MedicineBall.new()
		world.add_child(ball)
		ball.global_position = Vector3(0, MedicineBall.RADIUS + 0.01, 0)
		ball.linear_velocity = Vector3(sp, 0, 0)
		ball.angular_velocity = Vector3.UP.cross(ball.linear_velocity) / MedicineBall.RADIUS
		var far := 0.0
		var gone := false
		var tb := 0.0
		while tb < 8.0:
			await physics_frame
			tb += 1.0 / Engine.physics_ticks_per_second
			if not is_instance_valid(ball):
				gone = true
				break
			far = maxf(far, ball.global_position.x)
		reach[sp] = [far, gone]
	bl.free()
	var mb := MedicineBall.new()
	_check("7 kg ball (1:10 of the runner)", is_equal_approx(mb.mass, 7.0), "%.1f kg" % mb.mass)
	mb.free()
	var sx: Array = reach.values()
	_check("short rolls die out in the inner lanes", sx[0][0] > 2.2 and sx[1][0] < 7.1, "%.1f .. %.1f m" % [sx[0][0], sx[1][0]])
	_check("long rolls cross the whole track", sx[2][0] > 12.0, "%.1f m" % sx[2][0])
	_check("a ball at rest is collected", sx[0][1] and sx[1][1], "")

	print("\n=== %d passed, %d failed ===" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)
