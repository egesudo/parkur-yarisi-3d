extends Node
## Sound (autoload "Sfx"). Every sound is synthesised at start-up from noise and sine partials,
## so the game ships with no audio files. Buses: SFX and Crowd (both into Master), volumes from
## Settings. One-shots play through small pools of 3D / 2D players.
##
## The crowd is a looping murmur whose level follows the race: hushed for the countdown, rising as
## the leader nears the finish and as the pack bunches up, a cheer when the winner crosses.

const RATE := 22050
const POOL_3D := 14
const POOL_2D := 6

var streams := {}
var _p3: Array[AudioStreamPlayer3D] = []
var _p2: Array[AudioStreamPlayer] = []
var _i3 := 0
var _i2 := 0
var _crowd: AudioStreamPlayer
var _mgr: RaceManager
var _excite := 0.0
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_rng.seed = 7
	for bus in ["SFX", "Crowd"]:
		if AudioServer.get_bus_index(bus) < 0:
			AudioServer.add_bus()
			AudioServer.set_bus_name(AudioServer.bus_count - 1, bus)
			AudioServer.set_bus_send(AudioServer.bus_count - 1, &"Master")
	_build_streams()
	for i in POOL_3D:
		var p := AudioStreamPlayer3D.new()
		p.bus = &"SFX"
		p.unit_size = 6.0
		p.max_distance = 90.0
		p.attenuation_filter_cutoff_hz = 9000.0
		add_child(p)
		_p3.append(p)
	for i in POOL_2D:
		var p := AudioStreamPlayer.new()
		p.bus = &"SFX"
		add_child(p)
		_p2.append(p)
	_crowd = AudioStreamPlayer.new()
	_crowd.bus = &"Crowd"
	_crowd.stream = streams.crowd
	_crowd.volume_db = -60.0
	add_child(_crowd)
	var s := get_node_or_null("/root/Settings")
	if s:
		s.changed.connect(_apply_volumes)
	_apply_volumes()


func _apply_volumes() -> void:
	var s := get_node_or_null("/root/Settings")
	if s == null:
		return
	for pair in [["Master", "master"], ["SFX", "sfx"], ["Crowd", "crowd"]]:
		var v: float = s.get_value(pair[1])
		var idx := AudioServer.get_bus_index(pair[0])
		AudioServer.set_bus_volume_db(idx, linear_to_db(maxf(v, 0.0001)))
		AudioServer.set_bus_mute(idx, v <= 0.001)


## Plays a one-shot. `at` = world position (3D, attenuated) or null (2D, UI).
func play(id: StringName, at: Variant = null, volume_db := 0.0, pitch := 1.0) -> void:
	var st: AudioStream = streams.get(id)
	if st == null:
		return
	if at is Vector3:
		var p := _p3[_i3]
		_i3 = (_i3 + 1) % POOL_3D
		p.stream = st
		p.global_position = at
		p.volume_db = volume_db
		p.pitch_scale = pitch
		p.play()
	else:
		var p := _p2[_i2]
		_i2 = (_i2 + 1) % POOL_2D
		p.stream = st
		p.volume_db = volume_db
		p.pitch_scale = pitch
		p.play()


# ------------------------------------------------------------------ crowd follows the race

func _process(delta: float) -> void:
	if _mgr == null or not is_instance_valid(_mgr):
		_mgr = get_tree().get_first_node_in_group(&"race_manager") as RaceManager
		if _mgr == null:
			if _crowd.playing:
				_crowd.stop()
			return
		_mgr.countdown_tick.connect(_on_tick)
		_mgr.runner_finished.connect(_on_finished)
		_crowd.play()
	var target := 0.35
	match _mgr.state:
		RaceManager.RaceState.COUNTDOWN:
			target = 0.12                              # hush before the gun
		RaceManager.RaceState.RACING:
			var lead := 0.0
			var last := 1.0
			for r in _mgr.runners:
				var p := _mgr.progress_of(r)
				lead = maxf(lead, p)
				last = minf(last, p)
			var bunch := clampf(1.0 - (lead - last) * 40.0, 0.0, 1.0)   # within ~10 m
			target = 0.4 + 0.45 * pow(lead, 3.0) + 0.15 * bunch * lead
		RaceManager.RaceState.RESULTS:
			target = 0.55
	_excite = move_toward(_excite, target, delta * (0.6 if target > _excite else 0.25))
	_crowd.volume_db = linear_to_db(maxf(_excite, 0.001)) - 6.0
	_crowd.pitch_scale = 1.0 + 0.06 * _excite


func _on_tick(v: int) -> void:
	if v == 0:
		play(&"gun", null, -2.0)
	else:
		play(&"beep", null, -8.0)


func _on_finished(_r: RunnerBody, place: int, _t: float) -> void:
	if place == 1:
		play(&"cheer", null, -3.0)
		_excite = 1.0


# ------------------------------------------------------------------ synthesis

func _build_streams() -> void:
	streams.beep = _wav(_tone(0.16, [[880.0, 1.0]], 0.005, 0.12))
	streams.gun = _wav(_gun())
	streams.step = _wav(_step(0.07, 0.35, 140.0, 0.6))
	streams.step_water = _wav(_step(0.16, 0.12, 0.0, 1.0))
	streams.step_wood = _wav(_step(0.06, 0.5, 220.0, 0.45))
	streams.hurdle = _wav(_tone(0.32, [[540.0, 1.0], [1320.0, 0.5], [2210.0, 0.3]], 0.001, 0.07, 0.35))
	streams.thud = _wav(_thud())
	streams.splash = _wav(_splash())
	streams.boost = _wav(_sweep())
	streams.chime = _wav(_tone(0.35, [[1318.5, 0.6], [1975.5, 0.4]], 0.004, 0.12))
	streams.crowd = _wav(_crowd_loop(4.0), true)
	streams.cheer = _wav(_cheer())


## normalised to a common peak (headroom for several sounds at once); levels are set at play()
func _wav(data: PackedFloat32Array, loop := false, peak := 0.8) -> AudioStreamWAV:
	var m := 0.0001
	for v in data:
		m = maxf(m, absf(v))
	var k := peak / m
	var bytes := PackedByteArray()
	bytes.resize(data.size() * 2)
	for i in data.size():
		bytes.encode_s16(i * 2, int(clampf(data[i] * k, -1.0, 1.0) * 32000.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = RATE
	w.data = bytes
	if loop:
		w.loop_mode = AudioStreamWAV.LOOP_FORWARD
		w.loop_end = data.size()
	return w


## partials [[hz, amp], ...]; exponential decay tau; optional noise click at the start
func _tone(dur: float, partials: Array, attack: float, tau: float, click := 0.0) -> PackedFloat32Array:
	var n := int(dur * RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	for i in n:
		var t := float(i) / RATE
		var env := minf(t / attack, 1.0) * exp(-t / tau)
		var s := 0.0
		for p in partials:
			s += sin(TAU * p[0] * t * (1.0 + 0.002 * t)) * p[1] * exp(-t * p[0] / 4000.0)
		s += click * _rng.randf_range(-1.0, 1.0) * exp(-t / 0.004)
		out[i] = s * env * 0.6
	return out


func _gun() -> PackedFloat32Array:
	var n := int(1.1 * RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var lp := 0.0
	var lp2 := 0.0
	for i in n:
		var t := float(i) / RATE
		var x := _rng.randf_range(-1.0, 1.0)
		lp += 0.35 * (x - lp)
		lp2 += 0.04 * (x - lp2)
		var crack := lp * exp(-t / 0.035) * 1.4
		var body := sin(TAU * 70.0 * t) * exp(-t / 0.09) * 0.7
		var tail := lp2 * 3.0 * exp(-t / 0.35) * minf(t / 0.03, 1.0)   # stadium echo
		out[i] = crack + body + tail
	return out


## a foot strike: filtered noise burst plus a short low thump
func _step(dur: float, cutoff: float, thump_hz: float, tau: float) -> PackedFloat32Array:
	var n := int(dur * RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var lp := 0.0
	for i in n:
		var t := float(i) / RATE
		lp += cutoff * (_rng.randf_range(-1.0, 1.0) - lp)
		var env := minf(t / 0.002, 1.0) * exp(-t / (dur * tau))
		var thump := sin(TAU * thump_hz * t) * exp(-t / 0.018) if thump_hz > 0.0 else 0.0
		out[i] = (lp * 1.6 + thump * 0.8) * env
	return out


func _thud() -> PackedFloat32Array:
	var n := int(0.3 * RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var lp := 0.0
	for i in n:
		var t := float(i) / RATE
		lp += 0.08 * (_rng.randf_range(-1.0, 1.0) - lp)
		out[i] = (sin(TAU * (95.0 - 40.0 * t) * t) * 0.9 + lp * 2.0) * exp(-t / 0.08)
	return out


func _splash() -> PackedFloat32Array:
	var n := int(0.9 * RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var lp := 0.0
	var hp_l := 0.0
	for i in n:
		var t := float(i) / RATE
		var x := _rng.randf_range(-1.0, 1.0)
		lp += 0.5 * (x - lp)
		hp_l += 0.05 * (lp - hp_l)
		var bub := 1.0 + 0.6 * sin(TAU * 23.0 * t) * sin(TAU * 7.0 * t)
		out[i] = (lp - hp_l) * minf(t / 0.012, 1.0) * exp(-t / 0.22) * bub * 1.3
	return out


func _sweep() -> PackedFloat32Array:
	var n := int(0.5 * RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var ph := 0.0
	var lp := 0.0
	for i in n:
		var t := float(i) / RATE
		var f := 260.0 + 900.0 * pow(t / 0.5, 0.7)
		ph += TAU * f / RATE
		lp += 0.2 * (_rng.randf_range(-1.0, 1.0) - lp)
		var env := minf(t / 0.02, 1.0) * (1.0 - t / 0.5)
		out[i] = (sin(ph) * 0.45 + sin(ph * 2.0) * 0.2 + lp * 1.2) * env
	return out


## murmur: band-limited noise with a slow, uneven swell; the end cross-fades into the start
func _crowd_loop(dur: float) -> PackedFloat32Array:
	var n := int(dur * RATE)
	var fade := int(0.5 * RATE)
	var raw := PackedFloat32Array()
	raw.resize(n + fade)
	var lp := 0.0
	var lp2 := 0.0
	for i in n + fade:
		var t := float(i) / RATE
		var x := _rng.randf_range(-1.0, 1.0)
		lp += 0.18 * (x - lp)
		lp2 += 0.03 * (lp - lp2)
		var swell := 0.75 + 0.15 * sin(TAU * 0.5 * t) + 0.1 * sin(TAU * 1.3 * t + 1.0)
		raw[i] = (lp - lp2) * 2.2 * swell
	var out := PackedFloat32Array()
	out.resize(n)
	for i in n:
		out[i] = raw[i]
		if i < fade:
			var k := float(i) / fade
			out[i] = raw[i] * k + raw[n + i] * (1.0 - k)
	return out


func _cheer() -> PackedFloat32Array:
	var n := int(2.6 * RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var lp := 0.0
	var lp2 := 0.0
	for i in n:
		var t := float(i) / RATE
		lp += 0.3 * (_rng.randf_range(-1.0, 1.0) - lp)
		lp2 += 0.05 * (lp - lp2)
		var env := minf(t / 0.25, 1.0) * exp(-maxf(t - 0.6, 0.0) / 0.8)
		out[i] = (lp - lp2) * 2.4 * env * (1.0 + 0.2 * sin(TAU * 5.0 * t))
	return out
