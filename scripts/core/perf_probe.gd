class_name PerfProbe
extends Node
## Frame-time probe, off unless asked for: browser URL "?perf" (also "&bench=mixed|400h"),
## desktop "-- --perf [--bench=mixed]". Prints a summary every few seconds to the console
## (the browser console on the web) and every long frame ("hitch") with what was going on.
## bench = the race runs by itself (all AI, no start screen) for repeatable measurements.
## Experiments (not saved): q=0..3 graphics preset, scale=0.5..1 render scale, phys=Hz, shadows=0, splits=1|2|4, sdist=m, msaa=0, crowd=0, steps=N, athletes=0, fx=0, hud=0.
## Frame times are wall-clock: when a frame needs more physics steps than allowed, Godot slows
## game time down, so the engine's delta alone hides how slow the frames really are.

const REPORT_EVERY := 3.0
const HITCH_MS := 50.0

var _frames: PackedFloat32Array = []
var _t := 0.0
var _clock := 0.0
var _hitches := 0
var _proc := 0.0
var _phys := 0.0
var _mgr: RaceManager
var _last_us := 0
var _proc_start_us := 0
var _phys_us := 0
var _render := 0.0
var _vp: RID
var _game := 0.0
var _after_scripts_us := 0
var _server_us := 0      # physics engine (Jolt) steps: from our last _physics_process to the next start


static func args() -> Dictionary:
	var out := {}
	var raw := ""
	if OS.has_feature("web"):
		raw = str(JavaScriptBridge.eval("window.location.search", true)).trim_prefix("?").replace("&", " ")
	else:
		raw = " ".join(OS.get_cmdline_user_args()).replace("--", "")
	for part in raw.split(" ", false):
		var kv := part.split("=")
		out[kv[0]] = kv[1] if kv.size() > 1 else ""
	return out


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_priority = 1000
	process_physics_priority = 1000
	var a := args()
	print("[perf] on  renderer=%s  adapter=%s / %s  api=%s  window=%s  screen_hz=%.0f  physics=%d Hz (max %d steps)" % [
		RenderingServer.get_current_rendering_method(), RenderingServer.get_video_adapter_vendor(),
		RenderingServer.get_video_adapter_name(), RenderingServer.get_video_adapter_api_version(),
		DisplayServer.window_get_size(), DisplayServer.screen_get_refresh_rate(),
		Engine.physics_ticks_per_second, Engine.max_physics_steps_per_frame])
	if a.has("phys"):
		Engine.physics_ticks_per_second = int(a.phys)
	if a.has("steps"):
		Engine.max_physics_steps_per_frame = int(a.steps)
	if a.has("fx"):                         # fx=0: no particle emitters at all
		get_tree().node_added.connect(func(n: Node) -> void:
			if a.fx == "0" and (n is GPUParticles3D or n is CPUParticles3D):
				(n as Node3D).visible = false)
	if a.has("hud"):                        # hud=0: no race HUD (its per-frame canvas redraws)
		var off := func(n: Node) -> void:
			if a.hud == "0" and n is RaceHUD:
				n.process_mode = Node.PROCESS_MODE_DISABLED
				(n as CanvasLayer).visible = false
		get_tree().node_added.connect(off)
		(func() -> void:                    # the main scene is already in the tree by now
			for n in get_tree().root.find_children("*", "CanvasLayer", true, false):
				off.call(n)).call_deferred()
	if a.has("athletes"):                   # hide the athlete models (GPU share of the runners)
		get_tree().node_added.connect(func(n: Node) -> void:
			if n is RunnerVisual:
				(n as Node3D).visible = a.athletes != "0")
	if a.has("crowd"):
		StadiumBuilder.crowd_enabled = a.crowd != "0"
	if a.has("q") or a.has("scale") or a.has("shadows") or a.has("msaa") or a.has("splits") or a.has("sdist"):
		_override.call_deferred(a)
	_vp = get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(_vp, true)
	var first := _Start.new()               # runs before every other _process / _physics_process
	first.process_priority = -1000
	first.process_physics_priority = -1000
	first.set_meta(&"probe", self)
	add_child(first)
	if a.has("bench"):
		ModeMenu.shown = true
		var st := get_node_or_null(^"/root/Settings")
		if st:
			st.race_mode = StringName(a.bench if a.bench != "" else "mixed")
		get_tree().node_added.connect(func(n: Node) -> void:
			if n is RaceManager:
				(n as RaceManager).all_ai = true)


func _override(a: Dictionary) -> void:
	var g := get_parent()
	if a.has("q"):
		g.quality = clampi(int(a.q), 0, 3)
		g.apply()
	if a.has("scale"):
		get_viewport().scaling_3d_scale = float(a.scale)
	if a.has("msaa"):
		get_viewport().msaa_3d = Viewport.MSAA_DISABLED if a.msaa == "0" else Viewport.MSAA_2X
	if a.has("shadows"):
		for l in get_tree().get_nodes_in_group(&"sun"):
			l.shadow_enabled = a.shadows != "0"
	for l: DirectionalLight3D in get_tree().get_nodes_in_group(&"sun"):
		if a.has("splits"):                 # splits=1|2|4: shadow cascades
			l.directional_shadow_mode = {"1": DirectionalLight3D.SHADOW_ORTHOGONAL, "2": DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS}.get(a.splits, DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS)
		if a.has("sdist"):                  # sdist=m: shadow distance
			l.directional_shadow_max_distance = float(a.sdist)


func _physics_process(_d: float) -> void:
	_after_scripts_us = Time.get_ticks_usec()
	_phys_us += _after_scripts_us - _proc_start_us          # scripts' physics of this step


func _mark_start() -> void:
	_proc_start_us = Time.get_ticks_usec()
	if _after_scripts_us > 0:
		_server_us += _proc_start_us - _after_scripts_us
		_after_scripts_us = 0


func _process(delta: float) -> void:
	var now := Time.get_ticks_usec()
	if _last_us == 0:
		print("[perf] first frame at %.1f s after start" % (now / 1e6))
	elif now - _last_us > 1000000:
		print("[perf] stall %.1f s at %.1f s" % [(now - _last_us) / 1e6, now / 1e6])
	var ms := (now - _last_us) / 1000.0 if _last_us > 0 else delta * 1000.0
	_last_us = now
	_frames.append(ms)
	_proc += (now - _proc_start_us) / 1000.0
	_phys += _phys_us / 1000.0
	_phys_us = 0
	_render += RenderingServer.viewport_get_measured_render_time_cpu(_vp)
	_game += delta
	_t += ms / 1000.0
	_clock += ms / 1000.0
	if _mgr == null:
		_mgr = get_tree().get_first_node_in_group(&"race_manager") as RaceManager
	if ms > HITCH_MS and _clock > 1.0:
		_hitches += 1
		print("[perf] hitch %.0f ms at %.1f s  state=%s  objects=%d" % [ms, _clock, _state(),
			Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME)])
	if _t >= REPORT_EVERY:
		var s := _frames.duplicate()
		s.sort()
		var n := s.size()
		var avg := 0.0
		for f in s:
			avg += f
		avg /= n
		print("[perf] %5.1f s %-9s fps %5.1f  frame avg %5.1f p95 %5.1f max %5.1f ms  scripts proc %4.1f phys %4.1f  engine phys %4.1f  render cpu %4.1f ms  bodies %d pairs %d  game speed %.2f  draws %d prims %dk  hitches %d" % [
			_clock, _state(), n / _t, avg, s[int(n * 0.95)], s[n - 1], _proc / n, _phys / n, _server_us / 1000.0 / n, _render / n,
			Performance.get_monitor(Performance.PHYSICS_3D_ACTIVE_OBJECTS), Performance.get_monitor(Performance.PHYSICS_3D_COLLISION_PAIRS),
			_game / _t,
			Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
			int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME) / 1000.0), _hitches])
		_frames.clear()
		_t = 0.0
		_proc = 0.0
		_phys = 0.0
		_render = 0.0
		_game = 0.0
		_server_us = 0
		_hitches = 0


func _state() -> String:
	if _mgr == null:
		return "menu"
	return ["countdown", "racing", "results", "intro"][_mgr.state]


class _Start extends Node:
	func _process(_d: float) -> void:
		get_meta(&"probe")._mark_start()

	func _physics_process(_d: float) -> void:
		get_meta(&"probe")._mark_start()
