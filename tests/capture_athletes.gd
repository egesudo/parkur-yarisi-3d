extends SceneTree
## Athletes in the real stadium race (AI-driven, chase camera + a side camera on a rival):
## blocks, drive phase, bend lean, hurdles, late-race sweat; frame time. -- <outdir>

func _initialize() -> void:
	var out: String = OS.get_cmdline_user_args()[0] if OS.get_cmdline_user_args().size() > 0 else "user://athletes"
	DirAccess.make_dir_recursive_absolute(out)
	StadiumBuilder.crowd_enabled = not OS.get_cmdline_user_args().has("nocrowd")
	var scene: Node = load("res://scenes/levels/stadium.tscn").instantiate()
	var mgr: RaceManager = scene.get_node("RaceManager")
	mgr.play_intro = false
	mgr.all_ai = true
	mgr.ai_seed = 3
	root.add_child(scene)
	await process_frame
	await process_frame
	mgr.camera.set_mode(FollowCamera.Mode.CHASE)
	for k in ["0", "1", "2"]:      # A/B: hide one crowd LOD ("nolod2" ...)
		if OS.get_cmdline_user_args().has("nolod" + k):
			for n in scene.find_children("Crowd*_" + k, "MultiMeshInstance3D", true, false):
				(n as MultiMeshInstance3D).layers = 0
	var side := Camera3D.new()
	side.fov = 30.0
	scene.add_child(side)
	# race time -> (shot name, side camera?)
	var shots := [[-1.5, "a0_set", true], [0.5, "a1_drive", true], [1.4, "a2_drive2", true], [12.5, "a3_bend", false],
		[13.2, "a4_bend_side", true], [42.0, "a6_late", true], [49.6, "a7_finish", true]]
	var frames := 0
	var slow := 0
	var t_acc := 0.0
	while not shots.is_empty() and mgr.race_time < 60.0:
		await process_frame
		var t := mgr.race_time if mgr.state == RaceManager.RaceState.RACING else -mgr._countdown_left
		if mgr.state == RaceManager.RaceState.RACING:
			frames += 1
			var dt := get_root().get_process_delta_time()
			t_acc += dt
			if dt > 1.0 / 60.0:
				slow += 1
		var rival: RunnerBody = mgr.runners[1]
		if shots[0][2]:
			var f := rival.facing
			var right := f.cross(Vector3.UP).normalized()
			side.global_position = rival.global_position + right * -4.2 + f * 0.6 + Vector3.UP * 1.0
			side.look_at(rival.global_position + Vector3.UP * 0.9 + f * 0.6)
			side.make_current()
		else:
			mgr.camera.active_camera().make_current()
		if t >= shots[0][0]:
			await process_frame
			root.get_texture().get_image().save_png(out.path_join(shots[0][1] + ".png"))
			print("shot %s at %.2f s, rival %.2f m/s, sweat %.2f" % [shots[0][1], t, rival.planar_speed,
				(rival.get_node("RunnerVisual") as RunnerVisual).look.sweat if rival.has_node("RunnerVisual") else -1.0])
			shots.pop_front()
			var cam := get_root().get_viewport().get_camera_3d()
			var lod := [0, 0, 0]
			for n in scene.find_children("Crowd*", "MultiMeshInstance3D", true, false):
				var m := n as MultiMeshInstance3D
				var d := cam.global_position.distance_to(m.global_transform * m.get_aabb().get_center())
				if m.visible and d >= m.visibility_range_begin and (m.visibility_range_end == 0.0 or d < m.visibility_range_end):
					lod[int(String(m.name).get_slice("_", 2))] += m.multimesh.visible_instance_count
			print("   crowd drawn per LOD: ", lod)
			print("   draw calls %d, primitives %d, objects %d" % [
				RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
				RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME),
				RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_OBJECTS_IN_FRAME)])
	print("frames %d, mean %.1f ms, slower than 60 fps: %d" % [frames, 1000.0 * t_acc / maxi(frames, 1), slow])
	quit()
