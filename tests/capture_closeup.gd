extends SceneTree
## Close-ups of one athlete for detail review: -- <outdir> [character id] [clip] [time] [sweat] [exertion]
## c_front / c_back / c_legs / c_hand / c_face (+ c_pose_* when a clip is given)

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var out: String = args[0] if args.size() > 0 else "user://closeups"
	var cid: String = args[1] if args.size() > 1 else "characters/runner_player"
	var clip: String = args[2] if args.size() > 2 else ""
	var at: float = float(args[3]) if args.size() > 3 else 0.2
	var sweat: float = float(args[4]) if args.size() > 4 else 0.25
	var exertion: float = float(args[5]) if args.size() > 5 else 0.0
	DirAccess.make_dir_recursive_absolute(out)
	var world := Node3D.new()
	root.add_child(world)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.2, 0.22, 0.26)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.55, 0.58, 0.65)
	env.ambient_light_energy = 0.6
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.ssao_enabled = true
	root.msaa_3d = Viewport.MSAA_4X
	var we := WorldEnvironment.new()
	we.environment = env
	world.add_child(we)
	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-35, -35, 0)
	key.light_energy = 1.6
	key.shadow_enabled = true
	world.add_child(key)
	var rim := DirectionalLight3D.new()
	rim.rotation_degrees = Vector3(-20, 150, 0)
	rim.light_energy = 0.7
	world.add_child(rim)
	var m: Node3D = AssetLibrary.instantiate(cid)
	world.add_child(m)
	m.rotation_degrees.y = 180.0          # face the camera (model faces +Z in Godot)
	var look := AthleteLook.new()
	world.add_child(look)
	look.setup(m)
	look.set_condition(sweat, exertion)
	if not clip.is_empty():
		var ap := m.find_children("*", "AnimationPlayer", true, false)[0] as AnimationPlayer
		for a in ap.get_animation_list():
			if a.to_lower().contains(clip.to_lower()):
				ap.play(a)
				ap.seek(at, true)
				ap.pause()
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.current = true
	var shots := [
		["c_front", Vector3(0, 1.22, -1.15), Vector3(0, 1.18, 0), 40.0],
		["c_back", Vector3(0.2, 1.2, 1.15), Vector3(0, 1.15, 0), 40.0],
		["c_legs", Vector3(-0.9, 0.55, -0.75), Vector3(0, 0.45, 0), 42.0],
		["c_hand", Vector3(-0.55, 0.95, -0.4), Vector3(-0.26, 0.85, 0), 30.0],
		["c_face", Vector3(-0.12, 1.68, -0.5), Vector3(0, 1.65, 0), 30.0],
		["c_face_front", Vector3(0, 1.66, -0.62), Vector3(0, 1.655, 0), 24.0],
		["c_face_side", Vector3(-0.62, 1.66, -0.02), Vector3(0, 1.655, -0.02), 24.0],
		["c_shoulder", Vector3(-0.45, 1.5, -0.55), Vector3(-0.18, 1.38, 0), 34.0],
	]
	for s in shots:
		cam.fov = s[3]
		cam.look_at_from_position(s[1], s[2])
		for i in 6:
			await process_frame
		var name: String = s[0] + ("_" + clip if not clip.is_empty() else "")
		root.get_texture().get_image().save_png(out.path_join(name + ".png"))
		print("saved " + name)
	quit()
