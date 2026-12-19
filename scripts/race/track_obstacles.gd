class_name TrackObstacles
extends Node3D
## Places the race obstacles on the stadium oval in lane patterns and judges every pass.
##
## Layout (s = metres from the finish line, the race starts at s ~ 1.6):
##   bend 1         two ball chutes on the infield roll medicine balls across the lanes
##   back straight  five hurdle rows; each row leaves two lanes open (the gap moves row by row):
##                  jump them for boost, or weave through the gaps and save the jumps
##   bend 2         steeplechase barrier over all lanes + water pit, a hurdle row over the inner
##                  three lanes only (the short line costs a jump), a third ball chute
##
## Inside-lane balance: on a bend the inside lane is ~3.8 m shorter per lane per bend, so without
## a price everybody runs in lane 1. The price: ball chutes stand on the infield and most balls
## die out within the inner four lanes, and the bend-2 row only blocks the inner lanes.
##   home straight  banner gates: a full-width one, a sliding one, a mixed row
##                  (banner in the inner lanes / hurdles in the outer lanes), a second
##                  sliding one; the last 18 m are clear for the sprint finish
##
## Judging: each obstacle has a position s and a lane range. When a runner's s passes it while
## inside that range, the pass is clean if the runner did not stumble since it came within
## APPROACH metres and (hurdles) never touched it. Clean passes fill the boost meter
## (RunnerBody.add_boost) and emit RunnerBody.obstacle_passed.

const APPROACH := 8.0
const HURDLE_400 := 0.914                  ## m, men's 400 m hurdles
const H400_FIRST := 45.0                   ## m from the start, then every 35 m: 10 hurdles,
const H400_SPACING := 35.0                 ## the last one 40 m before the finish
const REWARD := {&"hurdle": 0.09, &"barrier": 0.14, &"water": 0.10, &"banner": 0.12}

var track: StadiumTrack
var entries: Array[Dictionary] = []        # {s, d0, d1, kind, node}, sorted by s
var launchers: Array[BallLauncher] = []
var stats := {}                            # runner -> {clean: int, hit: int}
var _next := {}                            # runner -> index of the next entry
var _approach := {}                        # runner -> {entry index: stumble_count when approaching}


func build(t: StadiumTrack) -> void:
	track = t
	if t.staggered:
		_build_400h()
		return
	var lw := t.lane_width
	var n := t.lane_count
	# ---- bend 1: ball chutes
	_launcher(55.0)
	_launcher(92.0)
	# ---- back straight: hurdle rows with a moving two-lane gap
	var rows := [128.0, 141.0, 154.0, 167.0, 180.0]
	var gaps := [[1, 2], [3, 4], [5, 6], [7, 8], [4, 5]]
	for i in rows.size():
		for lane in range(1, n + 1):
			if lane in gaps[i]:
				continue
			_hurdle(rows[i], lane)
	# ---- bend 2: water jump
	var sb := 236.0
	var barrier := SteepleBarrier.new()
	barrier.name = "SteepleBarrier"
	barrier.width = t.track_width() + 0.2
	barrier.transform = t.frame(sb, t.track_width() * 0.5)
	add_child(barrier)
	_entry(sb, 0.0, t.track_width(), &"barrier", barrier)
	var pit := WaterPit.new()
	pit.name = "WaterPit"
	pit.width = t.track_width()
	pit.transform = t.frame(sb + 0.08, t.track_width() * 0.5)
	add_child(pit)
	_entry(sb + WaterPit.LENGTH, 0.0, t.track_width(), &"water", pit)
	for lane in range(1, 4):
		_hurdle(262.0, lane)
	_launcher(282.0)
	# ---- home straight: banner gates
	_banner(332.0, 1, n, 0.0, 0.0, Color(0.95, 0.30, 0.22), Color(1.0, 0.85, 0.25))
	_banner(348.0, 1, n, 4 * lw, 0.0, Color(0.15, 0.45, 0.95), Color(0.95, 0.95, 0.98), 4 * lw)
	_banner(364.0, 1, 4, 0.0, 0.0, Color(0.10, 0.65, 0.55), Color(0.98, 0.98, 0.95))
	for lane in range(5, n + 1):
		_hurdle(364.0, lane)
	_banner(380.0, 1, n, 4 * lw, 0.5, Color(0.65, 0.25, 0.85), Color(1.0, 0.85, 0.25), 4 * lw)
	_finish()


## 400 m hurdles: the hurdles stand at the same distance from each lane's (staggered) start,
## counted back from the finish (the last 40 m are clear in every lane)
func _build_400h() -> void:
	var t := track
	for lane in range(1, t.lane_count + 1):
		var full := t.lane_metres(t.total(), lane)
		for j in 10:
			var to_go := (t.total() - t.start_s) - (H400_FIRST + H400_SPACING * j)
			_hurdle(t.lane_s(full - to_go, lane), lane, HURDLE_400)
	_finish()


## entries in track order, then one batch draws all the hurdles
func _finish() -> void:
	entries.sort_custom(func(a, b): return a.s < b.s)
	var hurdles: Array[TrackHurdle] = []
	for e in entries:
		if e.kind == &"hurdle":
			hurdles.append(e.node)
	if hurdles.is_empty():
		return
	var batch := HurdleBatch.new()
	batch.name = "HurdleBatch"
	add_child(batch)
	batch.setup(hurdles)


func _entry(s: float, d0: float, d1: float, kind: StringName, node: Node, h := -1.0) -> void:
	if h < 0.0:
		h = SteepleBarrier.HEIGHT if kind == &"barrier" else TrackHurdle.BAR_HEIGHT
	entries.append({"s": s, "d0": d0, "d1": d1, "kind": kind, "node": node, "h": h})


func _hurdle(s: float, lane: int, height := TrackHurdle.BAR_HEIGHT) -> void:
	var h := TrackHurdle.new()
	h.name = "Hurdle_%d_%d" % [int(s), lane]
	h.height = height
	h.batched = true
	h.transform = track.frame(s, track.lane_centre(lane))
	add_child(h)
	_entry(s + 0.1, (lane - 1) * track.lane_width, lane * track.lane_width, &"hurdle", h, height)


## banner over lanes [l0, l1]; a moving one carries a banner of `bw` metres travelling `travel`
func _banner(s: float, l0: int, l1: int, travel: float, phase: float, ca: Color, cb: Color, bw := 0.0) -> void:
	var lw := track.lane_width
	var g := BannerGate.new()
	g.name = "Banner_%d" % int(s)
	g.span = (l1 - l0 + 1) * lw
	g.banner_width = bw if bw > 0.0 else g.span
	g.travel = travel
	g.period = 3.4
	g.phase = phase
	g.color_a = ca
	g.color_b = cb
	g.transform = track.frame(s, ((l0 - 1) + l1) * 0.5 * lw)
	add_child(g)
	_entry(s, (l0 - 1) * lw, l1 * lw, &"banner", g)


func _launcher(s: float) -> void:
	var l := BallLauncher.new()
	l.name = "BallLauncher_%d" % int(s)
	l.track = track
	l.s_pos = s
	var f := track.frame(s, -2.2)
	# +Z of the launcher = outward across the lanes
	l.transform = Transform3D(Basis(f.basis.z, Vector3.UP, -f.basis.x), f.origin)
	add_child(l)
	launchers.append(l)


# ------------------------------------------------------------------ judging

func _physics_process(_delta: float) -> void:
	if track == null:
		return
	var mgr := get_tree().get_first_node_in_group(&"race_manager") as RaceManager
	if mgr == null or mgr.state != RaceManager.RaceState.RACING:
		return
	for r in mgr.runners:
		if mgr.finish_order.has(r):
			continue
		if not stats.has(r):
			stats[r] = {"clean": 0, "hit": 0}
			_next[r] = 0
			_approach[r] = {}
		var sd := track.project(r.global_position)
		var i: int = _next[r]
		# a respawn can put the runner back: rewind
		while i > 0 and entries[i - 1].s > sd.x + 2.0:
			i -= 1
		while i < entries.size():
			var e: Dictionary = entries[i]
			if sd.x >= e.s - APPROACH and not _approach[r].has(i):
				_approach[r][i] = r.stumble_count
			if sd.x < e.s:
				break
			if sd.y >= e.d0 - 0.2 and sd.y <= e.d1 + 0.2 and _approach[r].has(i):
				_judge(r, e, _approach[r][i])
			i += 1
		_next[r] = i


func _judge(r: RunnerBody, e: Dictionary, stumbles_before: int) -> void:
	var clean: bool = r.stumble_count == stumbles_before
	if e.kind == &"hurdle" and (e.node as TrackHurdle).touched_by(r):
		clean = false
	if e.kind == &"banner":
		# a moving banner only counts when it was over the runner's lane
		var g := e.node as BannerGate
		var lx := g.to_local(r.global_position).x
		var ext := g.banner_extent()
		if lx < ext.x - 0.3 or lx > ext.y + 0.3:
			return
	if clean:
		stats[r].clean += 1
		r.add_boost(REWARD.get(e.kind, 0.08))
	else:
		stats[r].hit += 1
	r.obstacle_passed.emit(e.kind, clean)
