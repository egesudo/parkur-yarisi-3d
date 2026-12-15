extends SceneTree
## Side-view strips of the athlete's clips for animation review: -- <outdir> [character id]
##   g_<clip>.png : the clip frozen at evenly spaced phases, side by side (orthographic, ground line)
##   g_hurdle.png : Hurdle (left lead) take-off .. getaway, Hurdle_R (right lead) clearance / touchdown
##   g_other.png  : Set, Hurdle (3 moments), Jump, Fall, Stumble, Tired-over-Run

const STRIPS := {
	"Jog": 8, "Run": 8, "Sprint": 8,
}

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var out: String = args[0] if args.size() > 0 else "user://gait"
	var cid: String = args[1] if args.size() > 1 else "characters/runner_player"
	DirAccess.make_dir_recursive_absolute(out)
	root.size = Vector2i(1800, 560)
	for clip in STRIPS:
		var n: int = STRIPS[clip]
		var poses := []
		for i in n:
			poses.append([clip, float(i) / n, false])
		await _strip(out.path_join("g_%s.png" % clip.to_lower()), cid, poses)
	await _strip(out.path_join("g_hurdle.png"), cid, [
		["Hurdle", 0.0, true], ["Hurdle", 0.1, true], ["Hurdle", 0.233, true], ["Hurdle", 0.333, true],
		["Hurdle", 0.467, true], ["Hurdle", 0.6, true], ["Hurdle_R", 0.233, true], ["Hurdle_R", 0.467, true]])
	await _strip(out.path_join("g_other.png"), cid, [
		["Set", 0.0, true], ["Hurdle", 0.0, true], ["Hurdle", 0.233, true], ["Hurdle", 0.433, true],
		["Hurdle", 0.633, true], ["Jump", 0.3, true], ["Fall", 0.0, true], ["Stumble", 0.0, true]])
	quit()


func _strip(path: String, cid: String, poses: Array) -> void:
	var world := Node3D.new()
	root.add_child(world)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.2, 0.22, 0.26)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.6, 0.62, 0.68)
	env.ambient_light_energy = 0.7
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	world.add_child(we)
	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-40, -60, 0)
	key.light_energy = 1.5
	world.add_child(key)
	var ground := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(30, 0.01, 0.6)
	ground.mesh = bm
	ground.position = Vector3(0, -0.005, 0)
	world.add_child(ground)
	var spacing := 1.25
	var x0 := -spacing * (poses.size() - 1) * 0.5
	for i in poses.size():
		var m: Node3D = AssetLibrary.instantiate(cid)
		world.add_child(m)
		m.position = Vector3(x0 + spacing * i, 0, 0)
		m.rotation_degrees.y = 90.0              # facing +X (to the right of the strip)
		var ap := m.find_children("*", "AnimationPlayer", true, false)[0] as AnimationPlayer
		var name := ""
		for a in ap.get_animation_list():
			if a == poses[i][0] or a.ends_with("|" + poses[i][0]):
				name = a
		if name.is_empty():
			continue
		var anim := ap.get_animation(name)
		ap.play(name)
		# flagged entries give seconds, the others a fraction of the cycle
		var t: float = minf(poses[i][1], anim.length) if poses[i][2] else poses[i][1] * anim.length
		ap.seek(t, true)
		ap.pause()
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.keep_aspect = Camera3D.KEEP_WIDTH
	cam.size = spacing * poses.size() + 0.4
	cam.position = Vector3(0, 0.95, 8.0)
	cam.current = true
	for k in 6:
		await process_frame
	root.get_texture().get_image().save_png(path)
	print("saved ", path)
	world.queue_free()
	await process_frame
