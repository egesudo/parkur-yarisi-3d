class_name RaceHUD
extends CanvasLayer
## In-race UI, built in code (broadcast style, bold italic):
##   top-left     standings: place, flag, name, gap to the leader in seconds (time once in)
##   top-right    place "1 / 8" and the race timer under a stopwatch
##   right edge   upright mini map of the course with every runner and the finish flag
##   bottom-left  stamina: runner badge + bar; boost charges and the lane strip under it
##   bottom-right distance to go
##   centre       countdown (3, 2, 1, KOŞ!) and the intro title
##   lower third  finish strip for the player: place, time, gap to the personal best
##   results      standings table + podium hint, Enter to race again

@export var manager_path: NodePath

var manager: RaceManager

var _pos_big: Label
var _pos_small: Label
var _timer: Label
var _board: Standings
var _dist: DistancePanel
var _center: Label
var _toast: Label
var _quality: Label
var _results: PanelContainer
var _results_rows: VBoxContainer
var _toast_t := 0.0
var _center_t := 0.0
var _energy: EnergyPanel
var _map: MiniMap
var _hint: Label
var _speed_fx: ColorRect
var _fx_k := 0.0
var _rivals: Control
var _tip: Label
var _tip_t := 0.0
var _tips_done := {}
var _extra: Label
var _hooked := false
var _finish: PanelContainer
var _finish_main: Label
var _finish_sub: Label
var _finish_t := 0.0

const INK := Color(0.06, 0.07, 0.1, 0.78)
const ACCENT := Color(1.0, 0.78, 0.2)
const NAVY := Color(0.04, 0.07, 0.16, 0.8)
const BLUE := Color(0.13, 0.42, 0.95)

static var _italic: FontVariation


## bold italic face for the broadcast graphics (the bundled font, slanted and emboldened)
static func italic() -> FontVariation:
	if _italic == null:
		_italic = FontVariation.new()
		_italic.base_font = ThemeDB.fallback_font
		_italic.variation_embolden = 0.7
		_italic.variation_transform = Transform2D(Vector2(1, 0), Vector2(-0.2, 1), Vector2.ZERO)
	return _italic


func _ready() -> void:
	manager = get_node(manager_path)
	_build()
	manager.countdown_tick.connect(_on_tick)
	manager.runner_finished.connect(_on_runner_finished)
	manager.results_ready.connect(_on_results)
	manager.perfect_start.connect(func(r):
		if r == manager.player:
			toast("Mükemmel start!  + hız", 1.6))
	var gfx := get_node_or_null("/root/Graphics")
	if gfx:
		gfx.quality_changed.connect(func(_q): _show_quality(gfx.quality_name()))


# ------------------------------------------------------------------ layout

func _panel(rounded := 16) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = INK
	sb.set_corner_radius_all(rounded)
	sb.content_margin_left = 18
	sb.content_margin_right = 18
	sb.content_margin_top = 8
	sb.content_margin_bottom = 8
	return sb


func _label(size: int, color := Color.WHITE, outline := 10, slanted := false) -> Label:
	var l := Label.new()
	if slanted:
		l.add_theme_font_override("font", italic())
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_outline_color", Color(0.03, 0.03, 0.05))
	l.add_theme_constant_override("outline_size", outline)
	return l


func _build() -> void:
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)
	# first-person speed streaks (under everything else)
	_speed_fx = ColorRect.new()
	_speed_fx.set_anchors_preset(Control.PRESET_FULL_RECT)
	_speed_fx.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sm := ShaderMaterial.new()
	sm.shader = load("res://shaders/speed_lines.gdshader")
	_speed_fx.material = sm
	_speed_fx.visible = false
	root.add_child(_speed_fx)
	_rivals = RivalMarkers.new()
	_rivals.manager = manager
	_rivals.set_anchors_preset(Control.PRESET_FULL_RECT)
	_rivals.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_rivals)
	_tip = _label(22, Color(1.0, 0.93, 0.7), 8)
	_tip.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_tip.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_tip.size = Vector2(900, 34)
	_tip.position = Vector2(-450, 136)
	_tip.modulate.a = 0.0
	root.add_child(_tip)

	# standings (top-left)
	_board = Standings.new()
	_board.manager = manager
	_board.position = Vector2(22, 20)
	_board.visible = false
	root.add_child(_board)

	# place + timer (top-right)
	var pv := VBoxContainer.new()
	pv.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	pv.position = Vector2(-280, 6)
	pv.custom_minimum_size = Vector2(256, 0)
	pv.add_theme_constant_override("separation", -10)
	root.add_child(pv)
	var hb := HBoxContainer.new()
	hb.alignment = BoxContainer.ALIGNMENT_END
	hb.add_theme_constant_override("separation", 20)        # the slanted digit leans over the gap
	pv.add_child(hb)
	_pos_big = _label(86, ACCENT, 12, true)
	_pos_big.text = "1"
	hb.add_child(_pos_big)
	_pos_small = _label(52, Color.WHITE, 10, true)
	_pos_small.text = "/ 8"
	_pos_small.size_flags_vertical = Control.SIZE_SHRINK_END
	hb.add_child(_pos_small)
	var th := HBoxContainer.new()
	th.alignment = BoxContainer.ALIGNMENT_END
	th.add_theme_constant_override("separation", 10)
	pv.add_child(th)
	var watch := Stopwatch.new()
	watch.custom_minimum_size = Vector2(34, 40)
	watch.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	th.add_child(watch)
	_timer = _label(38, Color.WHITE, 10, true)
	_timer.text = "00:00.00"
	th.add_child(_timer)

	# player's finish strip (TV-style lower third: the finish itself stays visible)
	_finish = PanelContainer.new()
	var fs := _panel(18)
	fs.content_margin_left = 34
	fs.content_margin_right = 34
	_finish.add_theme_stylebox_override("panel", fs)
	# placed in _process: centred, lower third (faces stay visible in the finish broadcast shot)
	_finish.custom_minimum_size = Vector2(560, 0)
	_finish.modulate.a = 0.0
	root.add_child(_finish)
	var fv := VBoxContainer.new()
	fv.add_theme_constant_override("separation", 0)
	_finish.add_child(fv)
	_finish_main = _label(58, ACCENT, 12)
	_finish_main.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	fv.add_child(_finish_main)
	_finish_sub = _label(26, Color(1, 1, 1, 0.92), 6)
	_finish_sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	fv.add_child(_finish_sub)

	# centre texts
	_center = _label(150, Color.WHITE, 24)
	_center.set_anchors_preset(Control.PRESET_CENTER)
	_center.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_center.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_center.size = Vector2(900, 220)
	_center.position = Vector2(-450, -200)
	_center.pivot_offset = _center.size * 0.5
	root.add_child(_center)
	_toast = _label(40, ACCENT, 12)
	_toast.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_toast.size = Vector2(900, 60)
	_toast.position = Vector2(-450, -210)
	root.add_child(_toast)
	_quality = _label(22, Color(1, 1, 1, 0.9), 6)
	_quality.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	_quality.position = Vector2(-330, -260)
	root.add_child(_quality)

	_hint = _label(18, Color(1, 1, 1, 0.65), 5)
	_hint.text = "WASD koş · Shift sprint · Space zıpla · Ctrl kay · R yeniden doğ · F4 grafik · F3 fizik"
	_hint.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_hint.position = Vector2(24, -40)
	root.add_child(_hint)

	# distance to go (bottom-right), every course
	_dist = DistancePanel.new()
	_dist.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	_dist.size = Vector2(330, 104)
	_dist.position = Vector2(-330, -128)
	root.add_child(_dist)

	# lane-race widgets (shown once we know the course is a lane course)
	_energy = EnergyPanel.new()
	_energy.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_energy.size = Vector2(470, 118)
	_energy.position = Vector2(20, -140)
	_energy.visible = false
	root.add_child(_energy)
	_map = MiniMap.new()
	_map.manager = manager
	_map.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_map.size = Vector2(140, 270)
	_map.position = Vector2(-168, 168)
	_map.visible = false
	root.add_child(_map)

	# results
	_results = PanelContainer.new()
	var rs := _panel(24)
	rs.content_margin_left = 36
	rs.content_margin_right = 36
	rs.content_margin_top = 26
	rs.content_margin_bottom = 26
	_results.add_theme_stylebox_override("panel", rs)
	_results.set_anchors_preset(Control.PRESET_CENTER_RIGHT)
	_results.position = Vector2(-640, -230)
	_results.custom_minimum_size = Vector2(580, 0)
	_results.visible = false
	root.add_child(_results)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 12)
	_results.add_child(vb)
	var title := _label(46, ACCENT, 12)
	title.text = "YARIŞ SONUCU"
	vb.add_child(title)
	_results_rows = VBoxContainer.new()
	_results_rows.add_theme_constant_override("separation", 8)
	vb.add_child(_results_rows)
	var again := _label(24, Color(1, 1, 1, 0.8), 6)
	again.text = "Enter: tekrar yarış"
	vb.add_child(again)


# ------------------------------------------------------------------ updates

func _process(delta: float) -> void:
	visible = manager != null and manager.player != null       # nothing to show over the start screen
	if not visible:
		return
	if not _hooked:
		_hook_player()
	var order := manager.standings()
	_pos_big.text = str(order.find(manager.player) + 1)
	_board.visible = manager.state == RaceManager.RaceState.RACING and order.size() > 1
	if _board.visible:
		_board.update(order, delta)
	var p0 := manager.player
	_dist.show_distance(manager.course.length() * (1.0 - manager.progress_of(p0)), manager.finish_order.has(p0))
	if _finish_t > 0.0:
		_finish_t -= delta
		_finish.modulate.a = clampf(_finish_t * 2.0, 0.0, minf(1.0, (4.2 - _finish_t) * 4.0))
		var vp := get_viewport().get_visible_rect().size     # lower third, just above the energy panel
		_finish.position = Vector2((vp.x - _finish.size.x) * 0.5, vp.y - 156.0 - _finish.size.y)
	if _energy.visible and manager.state == RaceManager.RaceState.RACING and manager.race_time > 10.0:
		_hint.modulate.a = move_toward(_hint.modulate.a, 0.0, delta)
	if _energy.visible:
		var p := manager.player
		_energy.stamina = p.stamina
		_energy.winded = p.winded
		_energy.sprinting = p.sprinting and p.input_sprint
		_energy.boost = p.boost_meter
		_energy.segments = p.boost_segments
		_energy.draft = p.draft
		_energy.lane = manager.course.lane_of(p.global_position)
		var pc = p.get_node_or_null("PlayerController")
		_energy.target_lane = pc.target_lane if pc is LaneRunController else _energy.lane
		_energy.lanes = manager.course.lane_count_total()
		_energy.color = p.get_meta(&"color", Color.WHITE)
		_energy.refresh()
		_map.refresh(delta)
		_update_fp_fx(p, delta)
		_update_tips(p, delta)
	_pos_small.text = "/ %d" % manager.runners.size()
	_timer.text = _fmt_time(manager.finish_times.get(manager.player, manager.race_time))   # stops at your finish
	if _toast_t > 0.0:
		_toast_t -= delta
		_toast.modulate.a = clampf(_toast_t * 2.0, 0.0, 1.0)
	if _center_t > 0.0:
		_center_t -= delta
		_center.modulate.a = clampf(_center_t * 2.5, 0.0, 1.0)
		_center.scale = Vector2.ONE * lerpf(1.0, 1.25, clampf(1.0 - _center_t, 0.0, 1.0))


func _hook_player() -> void:
	_hooked = true
	var p := manager.player
	var lane := manager.course.lane_mode
	_energy.visible = lane
	_map.visible = lane and not manager.course.map_outline().is_empty()
	if lane:
		_hint.text = "A/D şerit\nShift depar · S yavaşla\nSpace zıpla · Ctrl kay\nE hız patlaması · R geri dön\nC kamera · Esc menü"
		_hint.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
		_hint.position = Vector2(26, -268)   # above the stamina panel: the top-left belongs to the standings
	p.exhausted.connect(func(): toast("Nefes nefese! Depar için soluklan", 2.0))
	p.boost_fired.connect(func(): _energy.flash = 1.0)
	p.boost_gained.connect(func(_m): _energy.gain_flash = 1.0)
	p.obstacle_passed.connect(_on_obstacle_passed)
	p.stumbled.connect(func(_s): toast("Takıldın!", 1.2))
	manager.state_changed.connect(_on_state)
	if manager.state == RaceManager.RaceState.INTRO:
		_on_state(manager.state)


const OBSTACLE_NAMES := {&"hurdle": "Engel", &"barrier": "Bariyer", &"water": "Su atlama", &"banner": "Pankart"}


func _on_obstacle_passed(kind: StringName, clean: bool) -> void:
	if clean:
		toast("Temiz geçiş: %s  + hız" % OBSTACLE_NAMES.get(kind, "engel"), 1.2)


func _on_state(s: int) -> void:
	if s == RaceManager.RaceState.INTRO:
		_center.text = "400 m"
		_center.add_theme_color_override("font_color", Color.WHITE)
		_center_t = 2.2
		toast("Space: geç", 4.0)


func _on_tick(v: int) -> void:
	_center.text = "KOŞ!" if v == 0 else str(v)
	if v == 3:
		toast("KOŞ! anında Shift'e bas: mükemmel start", 2.8)
	_center.add_theme_color_override("font_color", ACCENT if v == 0 else Color.WHITE)
	_center_t = 1.0
	_center.scale = Vector2.ONE


func _on_runner_finished(r: RunnerBody, place: int, time: float) -> void:
	if r != manager.player:
		return                                   # rivals: their time appears in the standings tower
	_finish_main.text = "FİNİŞ  ·  %d." % place
	var sub := _fmt_time(time)
	var key := get_tree().current_scene.scene_file_path if get_tree().current_scene else ""
	var records: Dictionary = get_node(^"/root/Settings").records
	if not manager.all_ai and records.has(key):
		var d: float = time - records[key]
		sub += "   ·   rekor %s%.2f sn" % ["+" if d >= 0.0 else "−", absf(d)]
	_finish_sub.text = sub
	_finish_sub.add_theme_color_override("font_color", ACCENT if sub.contains("−") else Color(1, 1, 1, 0.92))
	_finish_t = 4.2


func _update_fp_fx(p: RunnerBody, delta: float) -> void:
	var cam := manager.camera
	var fp_on := cam != null and cam.mode == FollowCamera.Mode.FIRST_PERSON and cam.is_on_air()
	var racing := manager.state == RaceManager.RaceState.RACING and not manager.finish_order.has(p)
	var k := 0.0
	if fp_on and racing:
		k = smoothstep(9.0, 12.5, p.planar_speed) * 0.7 + clampf(p._speed_bonus / maxf(p.boost_extra_speed, 0.1), 0.0, 1.0) * 0.6
		k *= get_node(^"/root/Settings").get_value("shake") * 0.5 + 0.5
	var mat := _speed_fx.material as ShaderMaterial
	_fx_k = move_toward(_fx_k, minf(k, 1.0), delta * 2.0)
	var cur := _fx_k
	mat.set_shader_parameter("intensity", cur)
	mat.set_shader_parameter("aspect", _speed_fx.size.x / maxf(_speed_fx.size.y, 1.0))
	_speed_fx.visible = cur > 0.01
	_rivals.first_person = fp_on
	_rivals.left_top = _board.position.y + _board.size.y + 30.0 if _board.visible else 0.0
	_rivals.visible = racing
	if racing:
		_rivals.queue_redraw()


## First race only: one short tip per mechanic, the first time it matters.
func _update_tips(p: RunnerBody, delta: float) -> void:
	if _tip_t > 0.0:
		_tip_t -= delta
		_tip.modulate.a = clampf(_tip_t * 2.0, 0.0, 1.0)
		return
	var st := get_node(^"/root/Settings")
	if st.tips_seen or manager.all_ai or manager.state != RaceManager.RaceState.RACING:
		return
	var track := manager.course as StadiumTrack
	if p.draft > 0.3:
		_tip_once("draft", "Rüzgâr arkası: rakibin hemen arkasında hava direnci azalır, hız patlaması dolar")
	elif p.boost_meter >= 1.0 / p.boost_segments:
		_tip_once("boost", "Hız patlaması hazır: E ile kullan, en iyisi düzlükte")
	elif p.stamina < 0.3:
		_tip_once("stamina", "Dayanıklılık azalıyor: Shift'i bırakıp soluklan, son düzlüğe sakla")
	if track and track.obstacles:
		var s := track.project(p.global_position).x
		for e in track.obstacles.entries:
			var ahead: float = e.s - s
			if ahead > 4.0 and ahead < 24.0:
				match e.kind:
					&"hurdle":
						_tip_once("hurdle", "Engel: Space ile zıpla. Temiz geçiş hız patlaması doldurur; boş şeritten de geçebilirsin")
					&"banner":
						_tip_once("banner", "Pankart: Ctrl ile altından kay. Hareketli olanların zamanlamasını kolla")
					&"barrier":
						_tip_once("water", "Su engeli: bariyerin üstüne zıpla, uzun atlarsan derin sudan kurtulursun")
				break


func _tip_once(id: String, text: String) -> void:
	if _tips_done.has(id) or _tip_t > 0.0:
		return
	_tips_done[id] = true
	_tip.text = text
	_tip_t = 4.5


func _on_results(results: Array) -> void:
	for c in _results_rows.get_children():
		c.queue_free()
	for e in results:
		var r: RunnerBody = e.runner
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 14)
		var place := _label(34, ACCENT if e.place == 1 else Color.WHITE, 8)
		place.text = "%d." % e.place
		place.custom_minimum_size = Vector2(56, 0)
		row.add_child(place)
		var sw := ColorRect.new()
		sw.color = r.get_meta(&"color", Color.WHITE)
		sw.custom_minimum_size = Vector2(22, 22)
		sw.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(sw)
		var name_l := _label(32, ACCENT if r == manager.player else Color.WHITE, 8)
		name_l.text = r.display_name
		name_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(name_l)
		var t := _label(30, Color(1, 1, 1, 0.9), 8)
		t.text = _fmt_time(e.time) if e.finished else "bitiremedi"
		row.add_child(t)
		_results_rows.add_child(row)
	_results_rows.add_child(_result_extras(results))
	_results.visible = true


## Below the standings: the player's clean obstacle passes and personal best on this course.
func _result_extras(results: Array) -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	var p := manager.player
	var track := manager.course as StadiumTrack
	if track and track.obstacles and track.obstacles.stats.has(p):
		var st: Dictionary = track.obstacles.stats[p]
		var l := _label(22, Color(1, 1, 1, 0.85), 5)
		l.text = "Temiz geçiş: %d / %d" % [st.clean, st.clean + st.hit]
		box.add_child(l)
	var mine: Dictionary = {}
	for e in results:
		if e.runner == p:
			mine = e
	var settings := get_node(^"/root/Settings")
	var key := get_tree().current_scene.scene_file_path if get_tree().current_scene else ""
	if not manager.all_ai and not key.is_empty() and mine.get("finished", false):
		var new_best: bool = settings.submit_time(key, mine.time)
		var l := _label(24, ACCENT if new_best else Color(1, 1, 1, 0.85), 6)
		l.text = ("YENİ KİŞİSEL REKOR!  %s" if new_best else "Kişisel rekor: %s") % _fmt_time(settings.records[key])
		box.add_child(l)
	if not manager.all_ai:
		settings.mark_tips_seen()
	return box




func toast(text: String, seconds := 2.5) -> void:
	_toast.text = text
	_toast_t = seconds


func _show_quality(name: String) -> void:
	_quality.text = "Grafik kalitesi: %s" % name
	_quality.modulate.a = 1.0
	var tw := create_tween()
	tw.tween_interval(1.5)
	tw.tween_property(_quality, "modulate:a", 0.0, 0.6)


static func _fmt_time(t: float) -> String:
	if t < 0.0:
		return "--:--.--"
	var m := int(t / 60.0)
	var s := fmod(t, 60.0)
	return "%02d:%05.2f" % [m, s]


## A panel's changing part: redrawn on its own, the panel's fixed artwork stays as it is.
## (Every redraw sends new buffers to the GPU, which is slow in a browser.)
class Layer:
	extends Control
	var paint: Callable

	static func on(panel: Control, painter: Callable) -> Layer:
		var l := Layer.new()
		l.paint = painter
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		panel.add_child(l)
		return l

	func _draw() -> void:
		paint.call(self)


# ------------------------------------------------------------------ standings (top-left)

class Standings:
	extends Control
	const ROW_H := 34.0
	const ROW_GAP := 2.0
	const W := 312.0
	var manager: RaceManager
	var _order: Array = []
	var _gap := {}                   # runner -> gap to the leader (s), smoothed
	var _flags := []
	var _texts: Layer
	var _text_t := 0.0

	func _init() -> void:
		_texts = Layer.on(self, _draw_texts)

	func update(order: Array, delta: float) -> void:
		var flags := []                      # the player can pick another flag in the pause menu
		for r: RunnerBody in order:
			flags.append(r.get_meta(&"flag", ""))
		var moved := order != _order or flags != _flags
		_order = order.duplicate()
		_flags = flags
		var length := manager.course.length()
		var lead := manager.progress_of(order[0])
		for r: RunnerBody in order:
			# broadcast "time behind": the distance gap at the runner's own pace
			var g := (lead - manager.progress_of(r)) * length / maxf(r.planar_speed, 3.0)
			_gap[r] = lerpf(_gap.get(r, g), g, 1.0 - exp(-4.0 * delta))
		_text_t -= delta
		if moved:
			size = Vector2(W, order.size() * (ROW_H + ROW_GAP) - ROW_GAP)
			queue_redraw()
		if moved or _text_t <= 0.0:
			_text_t = 0.1                    # the gaps count in hundredths: 10 times a second is plenty
			_texts.queue_redraw()

	func _draw() -> void:
		var b := ShapeBatch.new()
		for i in _order.size():
			var r: RunnerBody = _order[i]
			var y := i * (ROW_H + ROW_GAP)
			var me := r == manager.player
			b.draw_rect(Rect2(0, y, W, ROW_H), Color(0.1, 0.32, 0.8, 0.9) if me else RaceHUD.NAVY)
			b.draw_rect(Rect2(0, y, 40, ROW_H), RaceHUD.ACCENT if me else Color(0.07, 0.2, 0.52, 0.95))
			Flags.draw(b, str(r.get_meta(&"flag", "")), Rect2(50, y + 8, 28, 18))
		b.flush(self)

	## column by column: each font size is a texture of its own, so a column is one draw call
	func _draw_texts(l: Layer) -> void:
		if _order.is_empty():
			return
		var f := RaceHUD.italic()
		var first: RunnerBody = _order[0]
		var t_win: float = manager.finish_times.get(first, -1.0)
		for i in _order.size():
			l.draw_string(f, Vector2(0, i * (ROW_H + ROW_GAP) + 25), str(i + 1), HORIZONTAL_ALIGNMENT_CENTER, 40, 22,
				Color(0.05, 0.06, 0.1) if _order[i] == manager.player else Color.WHITE)
		for i in _order.size():
			l.draw_string(f, Vector2(88, i * (ROW_H + ROW_GAP) + 25), _order[i].display_name, HORIZONTAL_ALIGNMENT_LEFT, 150, 20, Color.WHITE)
		for i in _order.size():
			var r: RunnerBody = _order[i]
			var gap := ""
			if manager.finish_times.has(r):
				var t: float = manager.finish_times[r]
				gap = "%.2f" % t if i == 0 or t_win < 0.0 else "+%.2f" % (t - t_win)
			elif i == 0:
				gap = "—"
			else:
				gap = "+%.2f" % _gap.get(r, 0.0)
			l.draw_string(f, Vector2(W - 92, i * (ROW_H + ROW_GAP) + 25), gap, HORIZONTAL_ALIGNMENT_RIGHT, 82, 19, Color(1, 1, 1, 0.92))


class Stopwatch:
	extends Control

	func _draw() -> void:
		var c := Vector2(size.x * 0.5, size.y * 0.58)
		var rad := minf(size.x, size.y) * 0.36
		var b := ShapeBatch.new()
		b.draw_arc(c, rad, 0.0, TAU, 32, Color.WHITE, 3.0, true)
		b.draw_rect(Rect2(c.x - 4, c.y - rad - 7, 8, 4), Color.WHITE)
		b.draw_line(c + Vector2(rad * 0.75, -rad * 0.75), c + Vector2(rad * 0.95, -rad * 0.95), Color.WHITE, 3.0)
		b.draw_line(c, c + Vector2(0, -rad * 0.7), Color.WHITE, 2.5)
		b.draw_line(c, c + Vector2(rad * 0.5, 0), Color.WHITE, 2.5)
		b.flush(self)


# ------------------------------------------------------------------ distance to go (bottom-right)

class DistancePanel:
	extends Control
	var _text := ""

	## redraws only when the number changes
	func show_distance(metres: float, finished: bool) -> void:
		var t := "FİNİŞ" if finished else "%d m" % int(ceil(maxf(metres, 0.0)))
		if t != _text:
			_text = t
			queue_redraw()

	func _draw() -> void:
		var f := RaceHUD.italic()
		var bg := Color(0.03, 0.05, 0.12, 0.78)
		draw_polygon(PackedVector2Array([Vector2(0, 0), size * Vector2(1, 0), size, Vector2(0, size.y)]),
			PackedColorArray([Color(bg, 0.0), bg, bg, Color(bg, 0.0)]))
		draw_string(f, Vector2(0, 34), "KALAN MESAFE", HORIZONTAL_ALIGNMENT_RIGHT, size.x - 26, 20, Color(1, 1, 1, 0.9))
		draw_string(f, Vector2(0, 88), _text, HORIZONTAL_ALIGNMENT_RIGHT, size.x - 26, 54, Color.WHITE)


# ------------------------------------------------------------------ stamina panel (bottom-left)

class EnergyPanel:
	extends Control
	var stamina := 1.0
	var winded := false
	var sprinting := false
	var boost := 0.0
	var segments := 3
	var draft := 0.0
	var lane := 0
	var target_lane := 0
	var lanes := 8
	var color := Color.WHITE
	var flash := 0.0               # boost fired
	var gain_flash := 0.0          # a charge filled up
	var _bars: Layer
	var _shown := []               # what the bars show now

	func _init() -> void:
		_bars = Layer.on(self, _draw_bars)

	## redraws the bars when something visible changed (half a pixel of a bar, a label, a lane)
	func refresh() -> void:
		var blink := winded and fmod(Time.get_ticks_msec() / 250.0, 2.0) < 1.0
		var now := [roundi(stamina * 640.0), winded, blink, sprinting, roundi(boost * segments * 88.0), roundi(maxf(flash, gain_flash) * 12.0),
			draft > 0.05, lane, target_lane, color, segments, lanes]
		if now != _shown:
			_shown = now
			_bars.queue_redraw()

	func _process(delta: float) -> void:
		flash = maxf(flash - delta * 2.0, 0.0)
		gain_flash = maxf(gain_flash - delta * 1.5, 0.0)

	## parallelogram leaning like the italic type
	func _slant(r: Rect2, k := 8.0) -> PackedVector2Array:
		return PackedVector2Array([r.position + Vector2(k, 0), Vector2(r.end.x + k, r.position.y), r.end, Vector2(r.position.x, r.end.y)])

	func _draw() -> void:
		var f := RaceHUD.italic()
		var bg := Color(0.03, 0.05, 0.12, 0.78)
		var b := ShapeBatch.new()
		b.draw_polygon(PackedVector2Array([Vector2(56, 10), Vector2(size.x, 10), Vector2(size.x, size.y - 6), Vector2(56, size.y - 6)]),
			PackedColorArray([bg, Color(bg, 0.0), Color(bg, 0.0), bg]))
		# runner badge
		var c := Vector2(54, size.y * 0.5)
		b.draw_circle(c, 50, Color(0.04, 0.07, 0.16, 0.92))
		b.draw_arc(c, 48, 0.0, TAU, 48, RaceHUD.BLUE, 4.0, true)
		var w := Color.WHITE
		var o := c + Vector2(-50, -50)
		b.draw_circle(o + Vector2(60, 24), 7.5, w)
		for seg in [[Vector2(56, 34), Vector2(47, 58)], [Vector2(54, 38), Vector2(66, 48)], [Vector2(66, 48), Vector2(74, 40)],
				[Vector2(54, 38), Vector2(41, 44)], [Vector2(41, 44), Vector2(34, 55)], [Vector2(47, 58), Vector2(61, 68)],
				[Vector2(61, 68), Vector2(57, 84)], [Vector2(47, 58), Vector2(38, 71)], [Vector2(38, 71), Vector2(24, 73)]]:
			b.draw_line(o + seg[0], o + seg[1], w, 6.0, true)
		b.flush(self)
		draw_string(f, Vector2(X0, 38), "DAYANIKLILIK", HORIZONTAL_ALIGNMENT_LEFT, -1, 19, Color(1, 1, 1, 0.92))
		draw_string(f, Vector2(X0, 92), "E", HORIZONTAL_ALIGNMENT_LEFT, -1, 17, Color(1, 1, 1, 0.85))

	const X0 := 118.0

	func _draw_bars(l: Layer) -> void:
		var f := RaceHUD.italic()
		var b := ShapeBatch.new()
		# stamina
		var x0 := X0
		var bw := size.x - x0 - 30.0
		var bar := Rect2(x0, 46, bw, 18)
		b.draw_colored_polygon(_slant(bar), Color(1, 1, 1, 0.14))
		var fill := Rect2(bar.position, Vector2(bw * clampf(stamina, 0.0, 1.0), bar.size.y))
		if fill.size.x > 1.0:
			var c0 := Color(0.08, 0.36, 0.9)
			var c1 := Color(0.35, 0.78, 1.0)
			if winded:
				var blink := fmod(Time.get_ticks_msec() / 250.0, 2.0) < 1.0
				c0 = Color(0.75, 0.12, 0.12) if blink else Color(0.45, 0.08, 0.08)
				c1 = c0.lightened(0.3)
			elif stamina < 0.25:
				c1 = Color(1.0, 0.72, 0.25)
			b.draw_polygon(_slant(fill), PackedColorArray([c0, c1, c1, c0]))
		# boost charges + lane strip
		var gap := 6.0
		var sx := x0 + 20.0
		var sw := 44.0
		for i in segments:
			var r := Rect2(sx + i * (sw + gap), 80, sw, 12)
			b.draw_colored_polygon(_slant(r, 5.0), Color(1, 1, 1, 0.14))
			var k := clampf(boost * segments - i, 0.0, 1.0)
			if k > 0.0:
				var bc := (RaceHUD.ACCENT if k >= 1.0 else Color(0.9, 0.7, 0.25, 0.7)).lerp(Color.WHITE, maxf(flash, gain_flash) * 0.7)
				b.draw_colored_polygon(_slant(Rect2(r.position, Vector2(sw * k, r.size.y)), 5.0), bc)
		var lw := 14.0
		var lx := size.x - 30.0 - lanes * (lw + 3.0)
		for i in lanes:
			var n := i + 1
			var r := Rect2(lx + i * (lw + 3.0), 80, lw, 12)
			b.draw_rect(r, color if n == lane else Color(1, 1, 1, 0.18))
			if n == target_lane and target_lane != lane:
				b.draw_rect(r.grow(1.5), Color.WHITE, false, 2.0)
		b.flush(l)
		if sprinting:
			l.draw_string(f, Vector2(x0, 38), "DEPAR", HORIZONTAL_ALIGNMENT_RIGHT, bw, 17, RaceHUD.ACCENT)
		elif winded:
			l.draw_string(f, Vector2(x0, 38), "YORGUN", HORIZONTAL_ALIGNMENT_RIGHT, bw, 17, Color(1, 0.4, 0.4))
		if draft > 0.05:
			l.draw_string(f, Vector2(sx, 112), "rüzgâr arkası", HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(0.6, 0.85, 1.0))


# ------------------------------------------------------------------ mini map (right edge, upright)

class MiniMap:
	extends Control
	var manager: RaceManager
	var _outline := PackedVector3Array()
	var _dots: Layer
	var _dot_t := 0.0
	var _turn := false
	var _mid := Vector2.ZERO
	var _k := 1.0

	func _init() -> void:
		_dots = Layer.on(self, _draw_dots)

	## the runners move a few pixels per second on the map
	func refresh(delta: float) -> void:
		_dot_t -= delta
		if _dot_t <= 0.0:
			_dot_t = 0.06
			if _outline.is_empty():
				_load_outline()
			_dots.queue_redraw()

	func _to_map(p: Vector3) -> Vector2:
		var d := Vector2(p.x, p.z) - _mid
		if _turn:
			d = Vector2(-d.y, d.x)
		return size * 0.5 + d * _k

	func _load_outline() -> void:
		if manager == null or manager.course == null:
			return
		_outline = manager.course.map_outline()
		if _outline.is_empty():
			return
		queue_redraw()
		var lo := Vector2(INF, INF)
		var hi := Vector2(-INF, -INF)
		for p in _outline:
			lo = lo.min(Vector2(p.x, p.z))
			hi = hi.max(Vector2(p.x, p.z))
		_turn = (hi.x - lo.x) > (hi.y - lo.y)       # stand the oval upright
		var ext := hi - lo
		if _turn:
			ext = Vector2(ext.y, ext.x)
		var pad := 14.0
		_k = minf((size.x - 2 * pad) / ext.x, (size.y - 2 * pad) / ext.y)
		_mid = (lo + hi) * 0.5

	func _draw() -> void:
		if _outline.is_empty():
			return
		var b := ShapeBatch.new()
		var pts := PackedVector2Array()
		for p in _outline:
			pts.append(_to_map(p))
		pts.append(pts[0])
		b.draw_polyline(pts, Color(0.03, 0.04, 0.08, 0.55), 16.0, true)
		b.draw_polyline(pts, Color.WHITE, 11.0, true)
		b.draw_polyline(pts, Color(0.82, 0.24, 0.2), 6.5, true)
		# finish: chequered flag on a pole
		var fp := _to_map(_outline[0])
		b.draw_line(fp, fp + Vector2(0, -22), Color.WHITE, 2.0)
		for i in 4:
			for j in 3:
				b.draw_rect(Rect2(fp.x + 1 + i * 4, fp.y - 22 + j * 4, 4, 4), Color.WHITE if (i + j) % 2 == 0 else Color(0.05, 0.05, 0.07))
		b.flush(self)

	func _draw_dots(l: Layer) -> void:
		if _outline.is_empty():
			return
		var b := ShapeBatch.new()
		for r in manager.runners:
			if r == manager.player:
				continue
			var q := _to_map(r.global_position)
			b.draw_circle(q, 5.5, Color(0.03, 0.03, 0.05))
			b.draw_circle(q, 4.0, r.get_meta(&"color", Color.WHITE))
		if manager.player:
			var q := _to_map(manager.player.global_position)
			b.draw_circle(q, 8.5, Color.WHITE)
			b.draw_circle(q, 6.0, manager.player.get_meta(&"color", Color.WHITE))
		b.flush(l)


class RivalMarkers:
	extends Control
	var manager: RaceManager
	var first_person := false
	var left_top := 0.0                         ## left-edge markers start below the standings tower

	func _draw() -> void:
		var track := manager.course as StadiumTrack if manager else null
		if track == null or manager.player == null:
			return
		var p := manager.player
		var ps := track.project(p.global_position)
		var font := get_theme_default_font()
		var slots := {-1: 0, 1: 0}
		var b := ShapeBatch.new()
		var labels := []                         # drawn after all the arrows: [text, position, alpha]
		var placed := {-1: [], 1: []}            # marker heights used on each edge (no overlaps)
		for r in manager.runners:
			if r == p or manager.finish_order.has(r):
				continue
			var rs := track.project(r.global_position)
			var ds := wrapf(rs.x - ps.x, -200.0, 200.0)
			var dd := rs.y - ps.y
			var lo := -12.0
			var hi := 1.2 if first_person else -1.5
			if ds < lo or ds > hi or absf(dd) > 6.0:
				continue
			var side: int = -1 if dd < 0.0 else 1
			if absf(dd) < 0.4:
				side = -1 if slots[-1] <= slots[1] else 1     # straight behind: whichever edge is free
			var near := 1.0 - clampf(-ds / 12.0, 0.0, 1.0)
			var y: float = size.y * (0.42 + 0.22 * (1.0 - near))
			if side < 0:
				y = maxf(y, left_top)
			# push down past any marker closer than 40 px. The pushed position is 42 px below,
			# so float rounding can never leave it "still too close" (that looped forever);
			# the pass count is bounded anyway.
			for _pass in placed[side].size():
				var moved := false
				for py in placed[side]:
					if absf(y - py) < 40.0:
						y = py + 42.0
						moved = true
				if not moved:
					break
			placed[side].append(y)
			slots[side] += 1
			var x := 26.0 if side < 0 else size.x - 26.0
			var col: Color = r.get_meta(&"color", Color.WHITE)
			col.a = lerpf(0.45, 1.0, near)
			var w := 14.0 + 10.0 * near
			var pts := PackedVector2Array([Vector2(x - side * w, y - w), Vector2(x, y), Vector2(x - side * w, y + w)])
			b.draw_colored_polygon(pts, col)
			b.draw_polyline(pts, Color(0, 0, 0, col.a * 0.6), 2.0)
			var text := "%s  %+.1f m" % [r.display_name, ds]
			var tw := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 18).x
			var tx := x - side * (w + 8.0) - (tw if side > 0 else 0.0)
			labels.append([text, Vector2(tx, y + 6.0), col.a])
		b.flush(self)
		for t in labels:
			draw_string_outline(font, t[1], t[0], HORIZONTAL_ALIGNMENT_LEFT, -1, 18, 5, Color(0, 0, 0, t[2] * 0.8))
		for t in labels:
			draw_string(font, t[1], t[0], HORIZONTAL_ALIGNMENT_LEFT, -1, 18, Color(1, 1, 1, t[2]))
