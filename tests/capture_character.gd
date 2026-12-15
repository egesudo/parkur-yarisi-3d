extends SceneTree
## Character sheet capture (needs a GPU window, not headless):
##   godot --path . -s res://tests/capture_character.gd -- <output_dir>
## c01_turnaround.png : player athlete front / side / back (rest pose), like the reference sheet
## c02_poses.png      : the player's clips frozen mid-motion (Idle Run Sprint Jump Fall Slide Stumble)
## c03_roster.png     : all four athletes running

var _out := "user://captures"
var _world: Node3D
var _cam: Camera3D


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		_out = args[0]
	DirAccess.make_dir_recursive_absolute(_out)
	root.size = Vector2i(1600, 900)
	_go.call_deferred()


func _setup_stage() -> void:
	_world = Node3D.new()
	root.add_child(_world)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.22, 0.23, 0.25)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.75, 0.78, 0.85)
	env.ambient_light_energy = 0.55
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.ssao_enabled = true
	var we := WorldEnvironment.new()
	we.environment = env
	_world.add_child(we)
	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-35, 25, 0)
	key.light_energy = 1.6
	key.shadow_enabled = true
	_world.add_child(key)
	var rim := DirectionalLight3D.new()
	rim.rotation_degrees = Vector3(-20, 200, 0)
	rim.light_energy = 0.6
	_world.add_child(rim)
	var floor_mesh := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(40, 20)
	var fm := StandardMaterial3D.new()
	fm.albedo_color = Color(0.26, 0.27, 0.29)
	pm.material = fm
	floor_mesh.mesh = pm
	_world.add_child(floor_mesh)
	_cam = Camera3D.new()
	_cam.fov = 30
	_world.add_child(_cam)


func _clear_models() -> void:
	for c in _world.get_children():
		if c.has_meta(&"sheet"):
			c.queue_free()
	await process_frame


func _place(id: String, pos: Vector3, yaw_deg: float, clip := "", t := 0.0) -> Node3D:
	var m := AssetLibrary.instantiate(id)
	m.set_meta(&"sheet", true)
	_world.add_child(m)
	m.position = pos
	m.rotation_degrees.y = yaw_deg
	var players := m.find_children("*", "AnimationPlayer", true, false)
	if not players.is_empty():
		var ap := players[0] as AnimationPlayer
		if clip.is_empty():
			ap.stop()
		else:
			ap.play(clip)
			ap.seek(t, true)
			ap.pause()
	return m


func _shot(name: String) -> void:
	for i in 4:
		await process_frame
	var img := root.get_texture().get_image()
	var path := _out.path_join(name + ".png")
	img.save_png(path)
	print("saved ", path)


func _stats(id: String) -> void:
	var m := AssetLibrary.instantiate(id)
	var tris := 0
	var surfaces := 0
	for mi in m.find_children("*", "MeshInstance3D", true, false):
		var mesh := (mi as MeshInstance3D).mesh
		for si in mesh.get_surface_count():
			surfaces += 1
			var arr := mesh.surface_get_arrays(si)
			var idx = arr[Mesh.ARRAY_INDEX]
			tris += (idx.size() if idx != null else arr[Mesh.ARRAY_VERTEX].size()) / 3
	var sk := m.find_children("*", "Skeleton3D", true, false)
	var bones := (sk[0] as Skeleton3D).get_bone_count() if not sk.is_empty() else 0
	var ap := m.find_children("*", "AnimationPlayer", true, false)
	var clips: PackedStringArray = (ap[0] as AnimationPlayer).get_animation_list() if not ap.is_empty() else PackedStringArray()
	print("STATS %s tris=%d surfaces=%d bones=%d clips=%s" % [id, tris, surfaces, bones, ",".join(clips)])
	m.free()


func _go() -> void:
	for id in ["characters/runner_player", "characters/runner_ai1", "characters/runner_ai2", "characters/runner_ai3"]:
		_stats(id)
	_setup_stage()
	# 1) turnaround (rest pose): front faces the camera (+Z), side, back
	_place("characters/runner_player", Vector3(-1.3, 0, 0), 0.0)
	_place("characters/runner_player", Vector3(0, 0, 0), 90.0)
	_place("characters/runner_player", Vector3(1.3, 0, 0), 180.0)
	_cam.position = Vector3(0, 1.0, 7.2)
	_cam.look_at(Vector3(0, 0.92, 0))
	await _shot("c01_turnaround")
	# 2) poses, three-quarter view
	await _clear_models()
	var clips := [["Idle", 0.6], ["Run", 0.12], ["Sprint", 0.3], ["Jump", 0.2], ["Fall", 0.2], ["Slide", 0.1], ["Stumble", 0.1]]
	for i in clips.size():
		_place("characters/runner_player", Vector3(-3.6 + i * 1.2, 0, 0), 60.0, clips[i][0], clips[i][1])
	_cam.position = Vector3(0, 1.3, 9.5)
	_cam.look_at(Vector3(0, 0.8, 0))
	await _shot("c02_poses")
	# 3) roster running
	await _clear_models()
	var ids := ["characters/runner_player", "characters/runner_ai1", "characters/runner_ai2", "characters/runner_ai3"]
	for i in ids.size():
		_place(ids[i], Vector3(-2.1 + i * 1.4, 0, 0), 30.0, "Run", 0.1 + i * 0.15)
	_cam.position = Vector3(0, 1.2, 7.5)
	_cam.look_at(Vector3(0, 0.9, 0))
	await _shot("c03_roster")
	quit()
