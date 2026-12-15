extends SceneTree
## Spectator preview: front row = the 9 clips (mid-clip), back row = look variety. -- <outdir>

func _initialize() -> void:
	var out: String = OS.get_cmdline_user_args()[0] if OS.get_cmdline_user_args().size() > 0 else "user://crowd"
	DirAccess.make_dir_recursive_absolute(out)
	root.size = Vector2i(1600, 900)
	var data := CrowdData.load_all()
	var world := Node3D.new()
	root.add_child(world)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.25, 0.27, 0.3)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.6, 0.62, 0.68)
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	world.add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-45, 30, 0)
	world.add_child(sun)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var clip_t := [2.0, 1.5, 0.2, 1.5, 0.5, 0.3, 0.2, 0.3, 0.5]
	for row in 2:
		for i in 9:
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.use_colors = true
			mm.use_custom_data = true
			mm.mesh = data.meshes[0]
			mm.instance_count = 1
			var fem := i % 2 == 1
			var hair: int = [1, 2, 0, 3, 5, 4, 6, 2, 1][i]
			mm.set_instance_transform(0, Transform3D(Basis(), Vector3((i - 4) * 0.95, row * 0.6, -row * 1.6)))
			mm.set_instance_custom_data(0, Color(rng.randf(), float(i) / 8.0, float(hair + 8 * (i % 4) + (32 if i == 7 else 0)),
				(float(i % 3) * 0.24) + (0.5 if fem else 0.0)))
			mm.set_instance_color(0, Color.from_hsv(rng.randf(), 0.6, 0.8, rng.randf()))
			var n := MultiMeshInstance3D.new()
			n.multimesh = mm
			n.material_override = data.materials[0]
			world.add_child(n)
			if row == 0:
				n.set_instance_shader_parameter(&"force_clip", float(i))
				n.set_instance_shader_parameter(&"force_t", clip_t[i])
			else:
				n.set_instance_shader_parameter(&"force_clip", float([4, 4, 4, 4, 8, 8, 8, 8, 0][i]))
				n.set_instance_shader_parameter(&"force_t", [0.0, 0.3, 0.45, 0.7, 0.0, 0.3, 0.55, 0.8, 1.0][i])
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.look_at_from_position(Vector3(0, 1.6, 5.6), Vector3(0, 0.9, -0.6))
	cam.fov = 55
	cam.current = true
	for k in 8:
		await process_frame
	root.get_texture().get_image().save_png(out.path_join("crowd_clips.png"))
	cam.look_at_from_position(Vector3(-1.9, 1.4, 1.6), Vector3(-1.9, 1.05, 0))
	cam.fov = 40
	for k in 4:
		await process_frame
	root.get_texture().get_image().save_png(out.path_join("crowd_face.png"))
	print("saved")
	quit()
