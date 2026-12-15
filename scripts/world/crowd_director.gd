class_name CrowdDirector
extends Node
## Makes the stadium crowd react to the race. Per stand sector it only sets a mode and when it
## started (crowd shader instance uniforms); each spectator then picks a clip with their own
## delay and temperament, so the stands never move in lockstep.
##   before the gun      calm
##   the gun             applause everywhere
##   leader passing      applause where the leaders are, a little ahead of them
##   last ~110 m         standing ovation along the home straight, growing to the line
##   someone stumbles    "ohh" in the sectors next to them
##   finish              everybody up, then sit down and applaud, then calm
## It also drives the global `crowd_time` the shader animates with.

enum { CALM, APPLAUSE, OVATION, SIT_DOWN, OHH }
const MIN_DWELL := 1.4

var track: StadiumTrack
var sectors: Array[Dictionary] = []
var _t := 0.0
var _eval := 0.0
var _mgr: RaceManager
var _finish_t := -1.0


func add_sector(s: float, nodes: Array) -> void:
	sectors.append({"s": s, "nodes": nodes, "mode": CALM, "exc": 0.0, "since": -100.0, "hold": 0.0})


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS


func _process(delta: float) -> void:
	_t += delta
	RenderingServer.global_shader_parameter_set(&"crowd_time", _t)
	_eval -= delta
	if _eval > 0.0:
		return
	_eval = 0.2
	if _mgr == null:
		_mgr = get_tree().get_first_node_in_group(&"race_manager") as RaceManager
		if _mgr == null or _mgr.runners.is_empty():
			_mgr = null
			return
		for r in _mgr.runners:
			r.stumbled.connect(_on_stumble.bind(r))
	_update()


func _update() -> void:
	var total := track.total()
	var lead_s := 0.0
	var lead_p := -1.0
	for r in _mgr.runners:
		var p := _mgr.progress_of(r)
		if p > lead_p and not _mgr.finish_order.has(r):
			lead_p = p
			lead_s = track.project(r.global_position).x
	if _finish_t < 0.0 and not _mgr.finish_order.is_empty():
		_finish_t = _t
	var racing := _mgr.state == RaceManager.RaceState.RACING
	var home0 := total - track.straight - 25.0           # home straight and the end of bend 2
	for sec in sectors:
		if _t < sec.hold:
			continue
		var mode := CALM
		var exc := 0.0
		if _finish_t >= 0.0:
			var since := _t - _finish_t
			mode = OVATION if since < 9.0 else (APPLAUSE if since < 22.0 else CALM)
			exc = 0.85
		elif racing:
			var ds := wrapf(sec.s - lead_s, -total * 0.5, total * 0.5)
			if _mgr.race_time < 3.0 or (ds > -15.0 and ds < 28.0):
				mode = APPLAUSE
			if lead_p > 0.72 and sec.s > home0:
				mode = OVATION
				exc = remap(lead_p, 0.72, 1.0, 0.35, 0.8)
		if sec.mode == OVATION and mode != OVATION:
			mode = SIT_DOWN                  # those standing sit down first
		elif sec.mode == SIT_DOWN and mode == CALM:
			mode = SIT_DOWN                  # (calm after sitting down looks the same)
		_set_mode(sec, mode, exc)


func _set_mode(sec: Dictionary, mode: int, exc: float, hold := 0.0, force := false) -> void:
	if sec.mode == mode and absf(sec.exc - exc) < 0.08:
		return
	if not force and _t - sec.since < MIN_DWELL:
		return
	for n: GeometryInstance3D in sec.nodes:
		n.set_instance_shader_parameter(&"c_prev", float(sec.mode))
		n.set_instance_shader_parameter(&"c_mode", float(mode))
		n.set_instance_shader_parameter(&"c_t0", _t)
		n.set_instance_shader_parameter(&"c_exc", exc if mode != SIT_DOWN else sec.exc)
	sec.mode = mode
	if mode != SIT_DOWN:
		sec.exc = exc
	sec.since = _t
	sec.hold = _t + hold


func _on_stumble(_k: float, r: RunnerBody) -> void:
	if _mgr == null or _mgr.state != RaceManager.RaceState.RACING:
		return
	var s := track.project(r.global_position).x
	var total := track.total()
	for sec in sectors:
		if absf(wrapf(sec.s - s, -total * 0.5, total * 0.5)) < 22.0 and sec.mode in [CALM, APPLAUSE]:
			_set_mode(sec, OHH, sec.exc, 3.2, true)
