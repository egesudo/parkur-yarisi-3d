extends SceneTree
## Stadium visual + performance check (needs a GPU window, not headless):
##   godot --path . -s res://tests/capture_stadium.gd -- <output_dir>
## Plays the stadium race with four AI runners and saves screenshots; prints FPS, draw calls
## and triangles per view (current graphics preset, 1600x900).

var _out := "user://captures"
var _scene: Node
var _mgr: RaceManager
var _track: StadiumTrack
var _game_cam: Camera3D
var _free: Camera3D


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		_out = args[0]
	DirAccess.make_dir_recursive_absolute(_out)
	root.size = Vector2i(1600, 900)
	_go.call_deferred()


func _shot(name: String) -> void:
	for i in 3:
		await process_frame
	root.get_texture().get_image().save_png(_out.path_join(name + ".png"))
	print("saved ", name)


func _measure(label: String, seconds := 1.5) -> void:
	var frames := 0
	var t0 := Time.get_ticks_usec()
	var worst := 0.0
	var last := t0
	var draws := 0.0
	var prims := 0.0
	while Time.get_ticks_usec() - t0 < seconds * 1e6:
		await process_frame
		var now := Time.get_ticks_usec()
		worst = maxf(worst, (now - last) / 1000.0)
		last = now
		frames += 1
		draws += Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)
		prims += Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)
	var avg := (Time.get_ticks_usec() - t0) / 1000.0 / frames
	print("PERF %-14s avg %.2f ms (%.0f fps)  worst %.1f ms  draw calls %.0f  triangles %.0fk" % [label, avg, 1000.0 / avg, worst, draws / frames, prims / frames / 1000.0])


func _free_view(eye: Vector3, at: Vector3, fov := 60.0) -> void:
	_free.fov = fov
	_free.global_position = eye
	_free.look_at(at)
	_free.make_current()


func _wait_until(cond: Callable, limit := 60.0) -> void:
	var t := 0.0
	while not cond.call() and t < limit:
		await physics_frame
		t += 1.0 / Engine.physics_ticks_per_second


func _go() -> void:
	var t0 := Time.get_ticks_msec()
	_scene = load("res://scenes/levels/stadium.tscn").instantiate()
	_mgr = _scene.get_node("RaceManager")
	_mgr.all_ai = true
	_mgr.countdown_seconds = 3
	root.add_child(_scene)
	print("LOAD stadium scene ready in %d ms" % (Time.get_ticks_msec() - t0))
	_track = _scene.get_node("Course")
	_game_cam = _scene.get_node("FollowCamera").find_children("*", "Camera3D", true, false)[0]
	_free = Camera3D.new()
	_free.far = 2000.0
	_scene.add_child(_free)
	var crowd := 0
	for n in _track.find_children("Crowd*", "MultiMeshInstance3D", true, false):
		crowd += (n as MultiMeshInstance3D).multimesh.instance_count
	print("CROWD instances: %d (graphics preset %s)" % [crowd, root.get_node("Graphics").quality_name()])
	await process_frame
	# 0) the pre-race flyover
	if _mgr.state == RaceManager.RaceState.INTRO:
		await _wait_until(func(): return false, 1.3)
		await _shot("s00a_intro")
		await _wait_until(func(): return false, 1.6)
		await _shot("s00b_intro")
		await _wait_until(func(): return _mgr.state != RaceManager.RaceState.INTRO, 10.0)
	# 1) aerial view like the reference: high above the east bend, looking down the stadium into the sun
	var hl := _track.straight * 0.5
	_free_view(Vector3(hl + 62, 36, 22), Vector3(-25, 0, -4), 62.0)
	await _shot("s01_aerial")
	await _measure("aerial")
	# obstacle close-ups (still before the start)
	var mid := _track.track_width() * 0.5
	_free_view(_track.point(118.0, 9.6) + Vector3(0, 1.9, 0), _track.point(160.0, 2.0) + Vector3(0, 0.2, 0), 60.0)
	await _shot("s09_hurdle_rows")
	_free_view(_track.point(228.0, 11.0) + Vector3(0, 2.6, 0), _track.point(238.0, mid) + Vector3(0, 0.3, 0), 55.0)
	await _shot("s10_water_jump")
	_free_view(_track.point(322.0, 1.0) + Vector3(0, 1.4, 0), _track.point(350.0, mid) + Vector3(0, 1.3, 0), 60.0)
	await _shot("s11_banners")
	_free_view(_track.point(48.0, 3.0) + Vector3(0, 1.8, 0), _track.point(55.0, -2.2) + Vector3(0, 0.4, 0), 55.0)
	await _shot("s12_ball_chute")
	# 2) start line during the countdown (game camera)
	_game_cam.make_current()
	await _shot("s02_start")
	await _measure("start")
	# 3) first bend
	await _wait_until(func(): return _mgr.state == RaceManager.RaceState.RACING and _mgr.race_time > 6.0)
	await _shot("s03_bend")
	await _measure("bend")
	# 4) back straight, running into the sun
	await _wait_until(func(): return _mgr.race_time > 17.0)
	await _shot("s04_back_straight")
	await _measure("back straight")
	await _wait_until(func(): return _mgr.race_time > 29.5)
	await _shot("s04b_water")
	await _measure("water jump")
	await _wait_until(func(): return _mgr.race_time > 42.5)
	await _shot("s04c_banners")
	await _measure("banners")
	# 5) the crowd from track level, 6) the scoreboard
	_free_view(_track.point(130.0, 4.0) + Vector3(0, 1.7, 0), _track.point(130.0, 40.0) + Vector3(0, 14, 0), 70.0)
	await _shot("s05_crowd")
	var board: Node3D = _track.find_child("Scoreboard", true, false)
	if board:
		_free_view(board.global_transform * Vector3(0, 12, 45), board.global_transform * Vector3(0, 14.5, 0), 55.0)
		await _shot("s06_scoreboard")
	_game_cam.make_current()
	# 7) finish, 8) podium
	await _wait_until(func(): return _mgr.finish_order.size() > 0, 90.0)
	await _shot("s07_finish")
	await _wait_until(func(): return _mgr.state == RaceManager.RaceState.RESULTS, 90.0)
	await _wait_until(func(): return false, 1.0)
	await _shot("s08_podium")
	print("RACE results: ", _mgr.finish_order.map(func(r): return "%s %.1f" % [r.display_name, _mgr.finish_times[r]]))
	quit()
