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
var _img: Image                     ## 1 texel per sector: r previous mode, g mode, b since, a excitement
var _tex: ImageTexture
var _dirty := false


## The crowd materials read each sector's state from one small texture, so the MultiMeshes can
## span several sectors (fewer draw calls) and a mode change is one texel, not a node update.
func setup(sector_count: int, materials: Array) -> void:
	_img = Image.create(sector_count, 1, false, Image.FORMAT_RGBAF)
	_img.fill(Color(CALM, CALM, -1000.0, 0.5))
	_tex = ImageTexture.create_from_image(_img)
	for m: ShaderMaterial in materials:
		m.set_shader_parameter(&"sectors", _tex)


func add_sector(s: float) -> void:
	sectors.append({"s": s, "i": sectors.size(), "mode": CALM, "exc": 0.0, "since": -100.0, "hold": 0.0})


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS


func _process(delta: float) -> void:
	_t += delta
	RenderingServer.global_shader_parameter_set(&"crowd_time", _t)
	if _dirty:
		_tex.update(_img)
		_dirty = false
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
	_img.set_pixel(sec.i, 0, Color(float(sec.mode), float(mode), _t, exc if mode != SIT_DOWN else sec.exc))
	_dirty = true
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
