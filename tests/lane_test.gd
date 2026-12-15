extends SceneTree
## Lane racing checks on the stadium (headless, player driven by simulated key presses):
## auto-run, lane changes with A/D, holding the lane through a bend, sprint -> exhaustion,
## boost, slipstream.
## Run: godot --headless --path . --fixed-fps 120 -s res://tests/lane_test.gd

var _pass := 0
var _fail := 0
var mgr: RaceManager
var track: StadiumTrack
var p: RunnerBody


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


func _tap(action: String) -> void:
	Input.action_press(action)
	await physics_frame
	await physics_frame
	Input.action_release(action)
	await physics_frame


func _sd() -> Vector2:
	return track.project(p.global_position)


func _go() -> void:
	var scene: Node = load("res://scenes/levels/stadium.tscn").instantiate()
	mgr = scene.get_node("RaceManager")
	mgr.countdown_seconds = 1
	scene.get_node("Course").with_obstacles = false     # lane mechanics only (obstacles: obstacle_tests.gd)
	root.add_child(scene)
	track = scene.get_node("Course")
	while mgr.state != RaceManager.RaceState.RACING:
		await physics_frame
	p = mgr.player
	var pc := p.get_node("PlayerController") as LaneRunController
	_check("player uses the lane controller", pc != null)
	var start_lane := track.lane_of(p.global_position)

	await _wait(2.5)
	_check("auto-runs at pace", p.planar_speed > p.run_speed - 0.6, "%.2f m/s" % p.planar_speed)
	_check("stays in its start lane", track.lane_of(p.global_position) == start_lane, "lane %d" % track.lane_of(p.global_position))

	await _tap("move_right")
	var t0 := 0.0
	while track.lane_of(p.global_position) != start_lane + 1 and t0 < 2.0:
		await physics_frame
		t0 += 1.0 / Engine.physics_ticks_per_second
	_check("D: one lane out", track.lane_of(p.global_position) == start_lane + 1, "reached in %.2f s" % t0)
	await _wait(0.8)
	var err := absf(_sd().y - track.lane_centre(start_lane + 1))
	_check("settles on the lane centre", err < 0.2, "%.2f m off" % err)

	await _tap("move_left")
	await _tap("move_left")
	await _wait(1.4)
	_check("A A: two lanes in", track.lane_of(p.global_position) == start_lane - 1, "lane %d" % track.lane_of(p.global_position))

	# sprint until empty, watching the lane through the bend
	var lane_c := track.lane_centre(start_lane - 1)
	Input.action_press("sprint")
	await _wait(1.5)
	_check("sprint is faster", p.planar_speed > p.run_speed + 2.0, "%.2f m/s" % p.planar_speed)
	var worst := 0.0
	var t := 0.0
	var s_from := _sd().x
	while not p.winded and t < 20.0:
		await physics_frame
		t += 1.0 / Engine.physics_ticks_per_second
		worst = maxf(worst, absf(_sd().y - lane_c))
	_check("stamina runs out while sprinting", p.winded, "after %.1f s" % t)
	_check("holds the lane through the bend", worst < 0.35, "max %.2f m off over %.0f m" % [worst, _sd().x - s_from])
	await _wait(1.5)
	_check("winded: no sprint, slower", not p.sprinting and p.planar_speed < p.run_speed, "%.2f m/s" % p.planar_speed)
	Input.action_release("sprint")
	var st0 := p.stamina
	await _wait(3.0)
	_check("stamina recovers", p.stamina > st0 + 0.1, "%.2f -> %.2f" % [st0, p.stamina])

	# boost
	# (measured against the runner's own target speed: a runner behind may be pushing us)
	p.boost_meter = 1.0
	var v0 := p.target_speed()
	await _tap("boost")
	await _wait(0.4)
	_check("E fires a boost", p.planar_speed > v0 + 0.9 * p.boost_kick and p.boost_charges() == p.boost_segments - 1,
		"target %.2f -> %.2f m/s, %d charges left" % [v0, p.planar_speed, p.boost_charges()])
	await _wait(3.0)

	# slipstream: put an AI 2 m ahead in the same lane
	var ai := mgr.runners[1]
	var sd := _sd()
	ai.teleport(Transform3D(Basis(), track.point(sd.x + 2.2, sd.y) + Vector3(0, 0.05, 0)))
	var best := 0.0
	for i in 30:
		await physics_frame
		best = maxf(best, p.draft)
	_check("slipstream behind a runner", best > 0.3, "draft %.2f" % best)
	print("\n=== %d passed, %d failed ===" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)
