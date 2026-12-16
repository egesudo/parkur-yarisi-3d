extends SceneTree
## Screenshots of the start screen and of a 400 m hurdles start (needs a window).
## Run: godot --path . -s res://tests/capture_mode_menu.gd -- <output_dir>

func _initialize() -> void:
	_go.call_deferred()


func _shot(dir: String, name: String) -> void:
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(dir.path_join(name))
	print("saved ", name)


func _go() -> void:
	var dir: String = OS.get_cmdline_user_args()[0] if OS.get_cmdline_user_args().size() > 0 else "user://"
	DirAccess.make_dir_recursive_absolute(dir)
	root.size = Vector2i(1600, 900)
	var scene: Node = load(ProjectSettings.get_setting("application/run/main_scene")).instantiate()
	var mgr: RaceManager = scene.get_node("RaceManager")
	mgr.countdown_seconds = 2
	root.add_child(scene)
	while not mgr.has_node(^"ModeMenu"):      # the browser renderer compiles shaders first
		await process_frame
	for i in 90:
		await process_frame
	await _shot(dir, "m0_menu.png")
	var mm: ModeMenu = mgr.get_node("ModeMenu")
	mm._pick(StringName(OS.get_environment("PICK")) if OS.get_environment("PICK") != "" else &"400h")
	var tr0 := mgr.course as StadiumTrack
	for i in 60:
		await process_frame
		if i % 6 == 0 and mgr.player:
			var p := mgr.player
			print("f%d state %d s %.1f v %.1f ctl %s marks %s st %d" % [i, mgr.state, tr0.project(p.global_position).x, p.planar_speed, p.controls_enabled, p.on_marks, p.state])
	(mgr.camera as FollowCamera).set_mode(FollowCamera.Mode.CHASE, false) if mgr.camera.has_method("set_mode") else null
	while mgr.state != RaceManager.RaceState.COUNTDOWN:
		await process_frame
	for i in 30:
		await process_frame
	await _shot(dir, "m1_set_400h.png")
	var tr := mgr.course as StadiumTrack
	for r in mgr.runners:
		var sd := tr.project(r.global_position)
		print("%-12s start s %.1f d %.2f lane %d rem %.1f" % [r.display_name, sd.x, sd.y, tr.lane_of(r.global_position), tr.remaining_metres(sd.x, tr.lane_of(r.global_position))])
	while mgr.race_time < 9.0:
		await process_frame
	await _shot(dir, "m2_race_400h.png")
	for r in mgr.runners:
		var sd := tr.project(r.global_position)
		print("%-12s t9 s %.1f d %.2f v %.1f ctl %s" % [r.display_name, sd.x, sd.y, r.planar_speed, r.controls_enabled])
	quit()
