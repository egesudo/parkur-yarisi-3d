extends SceneTree
## First-person captures during an AI-driven race: -- <outdir>

func _initialize() -> void:
	var out: String = OS.get_cmdline_user_args()[0] if OS.get_cmdline_user_args().size() > 0 else "user://fp"
	DirAccess.make_dir_recursive_absolute(out)
	var scene: Node = load("res://scenes/levels/stadium.tscn").instantiate()
	var mgr: RaceManager = scene.get_node("RaceManager")
	mgr.play_intro = false
	mgr.all_ai = true
	mgr.ai_seed = 3
	root.add_child(scene)
	await process_frame
	await process_frame
	mgr.camera.set_mode(FollowCamera.Mode.FIRST_PERSON)
	var shots := {3.6: "fp0_start", 6.0: "fp1_sprint", 12.5: "fp2_bend", 15.3: "fp3_hurdles", 26.0: "fp4_water", 38.0: "fp5_banners"}
	var t := 0.0
	var frames := 0
	var ft := 0.0
	var worst := 0.0
	while t < 40.0:
		await process_frame
		var dt := root.get_process_delta_time() if false else get_root().get_process_delta_time()
		t = mgr.race_time + (3.0 if mgr.state != RaceManager.RaceState.RACING else 3.0)
		frames += 1
		var ms := Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
		for k in shots.keys():
			if t >= k:
				var img := root.get_texture().get_image()
				img.save_png(out.path_join(shots[k] + ".png"))
				print("shot %s at race %.1f s" % [shots[k], mgr.race_time])
				shots.erase(k)
	while not mgr.finish_order.has(mgr.player) and t < 80.0:
		await process_frame
		t += get_root().get_process_delta_time()
	for i in 70:
		await process_frame
	_shot(out, "fp6_finish_tv")
	var pm: PauseMenu = mgr.get_node("PauseMenu")
	pm.toggle()
	for i in 5:
		await process_frame
	_shot(out, "fp7_pause")
	pm._main.visible = false
	pm._settings.visible = true
	for i in 5:
		await process_frame
	_shot(out, "fp8_settings")
	pm.toggle()
	print("paused after toggle: %s" % paused)
	print("FP frames %d" % frames)
	quit()


func _shot(out: String, name: String) -> void:
	root.get_texture().get_image().save_png(out.path_join(name + ".png"))
	print("shot " + name)
