extends SceneTree
## Visual smoke test of the full race: player slot driven by AI, screenshots per section.
## Run (GPU window): godot --path . -s res://tests/capture_race.gd -- <output_dir>

var _out := "user://captures"

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		_out = args[0]
	DirAccess.make_dir_recursive_absolute(_out)
	_go.call_deferred()


func _shot(name: String) -> void:
	await process_frame
	await process_frame
	root.get_texture().get_image().save_png(_out.path_join(name + ".png"))
	print("saved ", name)


func _go() -> void:
	var scene: Node = load("res://scenes/levels/race.tscn").instantiate()
	var mgr: RaceManager = scene.get_node("RaceManager")
	mgr.all_ai = true
	mgr.finish_grace = 6.0
	root.add_child(scene)
	await create_timer(1.6).timeout
	await _shot("r01_countdown")
	var marks := [[28.0, "r02_spinners"], [86.0, "r03_pendulums"], [133.0, "r04_barricades"], [172.0, "r05_ice"], [222.0, "r06_platforms"], [257.0, "r07_ramp"], [270.0, "r08_air"], [283.0, "r09_finish"]]
	for m in marks:
		while mgr.player == null or mgr.player.global_position.z < m[0]:
			if mgr.state == RaceManager.RaceState.RESULTS:
				break
			await physics_frame
		await _shot(m[1])
	while mgr.state != RaceManager.RaceState.RESULTS:
		await physics_frame
	await create_timer(1.5).timeout
	await _shot("r10_podium")
	quit()
