extends SceneTree
## Visual smoke test: plays the test level with scripted input and saves screenshots.
## Run (needs a GPU window, not headless):
##   godot --path . -s res://tests/capture_screens.gd -- <output_dir>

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
	var img := root.get_texture().get_image()
	var path := _out.path_join(name + ".png")
	img.save_png(path)
	print("saved ", path)


func _wait(t: float) -> void:
	await create_timer(t).timeout


func _go() -> void:
	var level: Node = load("res://scenes/levels/test_level.tscn").instantiate()
	root.add_child(level)
	var p: RunnerBody = level.get_node("Player")
	level.get_node("Player/PlayerController").queue_free()   # scripted input instead
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	await _wait(1.0)
	await _shot("01_start")
	p.input_move = Vector3(0, 0, 1)
	p.input_sprint = true
	await _wait(1.6)
	await _shot("02_sprinting")
	while p.global_position.z < 26.5:
		await physics_frame
	p.request_slide()
	await _wait(0.35)
	await _shot("03_slide_under_bar")
	while p.global_position.z < 40.0:
		await physics_frame
	await _wait(0.25)
	await _shot("04_crates")
	await _wait(1.5)
	p.input_jump_held = true
	await _shot("05_big_ramp")
	await _wait(1.4)
	await _shot("06_ramp_launch")
	quit()
