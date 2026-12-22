extends SceneTree
## Hurdle assist for the player (stadium, real obstacles): the take-off mark shows before a
## barrier, an early press is held to the ideal take-off and clears the bar, and with the
## assist off the same early press jumps at once.
## Run: godot --headless --path . --fixed-fps 120 -s res://tests/hurdle_assist_test.gd

var _pass := 0
var _fail := 0
var mgr: RaceManager
var p: RunnerBody
var pc: LaneRunController


func _initialize() -> void:
	_go.call_deferred()


func _check(name: String, ok: bool, detail := "") -> void:
	if ok:
		_pass += 1
	else:
		_fail += 1
	print("  %s  %s  (%s)" % ["PASS" if ok else "FAIL", name, detail])


func _step() -> void:
	await physics_frame


## run until the player is `eta` s from the ideal take-off of a barrier ahead
func _approach(eta: float) -> bool:
	# one and a half physics steps wide: a narrower window can fall between two steps
	var window := 1.5 / Engine.physics_ticks_per_second
	for i in Engine.physics_ticks_per_second * 30:
		await _step()
		if p.is_grounded and p.hurdle_eta > eta - window and p.hurdle_eta <= eta:
			return true
	return false


## the hurdle the player is running at (first one ahead in its lane)
func _next_hurdle() -> TrackHurdle:
	var track := mgr.course as StadiumTrack
	var sd := track.project(p.global_position)
	for e: Dictionary in track.obstacles.entries:
		if e.s > sd.x and e.kind == &"hurdle" and sd.y >= e.d0 and sd.y <= e.d1:
			return e.node as TrackHurdle
	return null


## press jump now; returns [seconds until the take-off, 1 if the legs hit the hurdle]
func _early_jump() -> Array:
	var h := _next_hurdle()
	Input.action_press("jump")
	var t := 0.0
	var took := -1.0
	for i in Engine.physics_ticks_per_second * 2:
		await _step()
		if i == 1:
			Input.action_release("jump")
		if took < 0.0 and not p.is_grounded:
			took = t
		t += 1.0 / Engine.physics_ticks_per_second
	return [took, 1 if (h == null or h.touched_by(p)) else 0]


func _go() -> void:
	var scene: Node = load("res://scenes/levels/stadium.tscn").instantiate()
	mgr = scene.get_node("RaceManager")
	mgr.countdown_seconds = 1
	root.add_child(scene)
	var st := root.get_node_or_null(^"Settings")
	while mgr.state != RaceManager.RaceState.RACING:
		await _step()
	p = mgr.player
	pc = p.get_node("PlayerController") as LaneRunController
	if st:
		st.set_value("hurdle_assist", 1.0)

	_check("approaching a barrier", await _approach(1.0), "eta %.2f s" % p.hurdle_eta)
	await _step()
	_check("take-off mark shown on the track", pc._mark != null and pc._mark.visible)
	_check("an early press is held to the ideal take-off", await _approach(0.12))
	var r := await _early_jump()
	_check("... and it jumps at the ideal point", r[0] > 0.07 and r[0] < 0.14, "took off after %.3f s" % r[0])
	_check("... and clears the hurdle (legs never touch it)", r[1] == 0)

	if st:
		st.set_value("hurdle_assist", 0.0)
		_check("assist off: the same early press jumps at once", await _approach(0.12) and (await _early_jump())[0] < 0.03)
		st.set_value("hurdle_assist", 1.0)
	print("\n=== %d passed, %d failed ===" % [_pass, _fail])
	quit(1 if _fail > 0 else 0)
