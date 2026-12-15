class_name RaceHUD
extends CanvasLayer
## In-race UI, built in code:
##   top-left   position card  "2 / 4", live standings tower under it (gap to the leader, time once in)
##   top-centre course progress track with a marker per runner (player highlighted)
##   top-right  race timer
##   centre     countdown (3, 2, 1, KOŞ!) and the intro title
##   lower third finish strip for the player: place, time, gap to the personal best
##   results    standings table + podium hint, Enter to race again
## Lane courses (stadium) add:
##   bottom-centre  stamina bar, boost charges, lane strip (current + target lane)
##   under track    metres to go
##   bottom-right   mini map of the oval with every runner

@export var manager_path: NodePath

var manager: RaceManager

var _pos_big: Label
var _pos_small: Label
var _timer: Label
var _center: Label
var _toast: Label
var _quality: Label
var _track: ProgressTrack
var _results: PanelContainer
var _results_rows: VBoxContainer
var _toast_t := 0.0
var _center_t := 0.0
var _energy: EnergyPanel
var _map: MiniMap
var _to_go: Label
var _hint: Label
var _speed_fx: ColorRect
var _fx_k := 0.0
var _rivals: Control
var _tip: Label
var _tip_t := 0.0
var _tips_done := {}
var _extra: Label
var _hooked := false
var _tower: PanelContainer
var _tower_rows: Array = []                 # [place, swatch, name, gap] labels per row
var _finish: PanelContainer
var _finish_main: Label
var _finish_sub: Label
var _finish_t := 0.0

const INK := Color(0.06, 0.07, 0.1, 0.78)
const ACCENT := Color(1.0, 0.78, 0.2)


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


func _label(size: int, color := Color.WHITE, outline := 10) -> Label:
	var l := Label.new()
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

	# position card
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", _panel(20))
	card.position = Vector2(24, 20)
	root.add_child(card)
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 6)
	card.add_child(hb)
	_pos_big = _label(64, ACCENT, 12)
	_pos_big.text = "1"
	hb.add_child(_pos_big)
	_pos_small = _label(30, Color(1, 1, 1, 0.85), 8)
	_pos_small.text = "/ 4"
	_pos_small.size_flags_vertical = Control.SIZE_SHRINK_END
	hb.add_child(_pos_small)

	# live standings tower (rows are made when the runners exist)
	_tower = PanelContainer.new()
	var ts := _panel(14)
	ts.content_margin_left = 12
	ts.content_margin_right = 14
	_tower.add_theme_stylebox_override("panel", ts)
	_tower.position = Vector2(24, 128)
	_tower.custom_minimum_size = Vector2(286, 0)
	_tower.visible = false
	root.add_child(_tower)
	_tower.add_child(VBoxContainer.new())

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

	# progress track
	_track = ProgressTrack.new()
	_track.manager = manager
	_track.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_track.custom_minimum_size = Vector2(720, 64)
	_track.size = Vector2(720, 64)
	_track.position = Vector2(-360, 24)
	root.add_child(_track)

	# timer
	var tp := PanelContainer.new()
	tp.add_theme_stylebox_override("panel", _panel(14))
	tp.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	tp.position = Vector2(-220, 24)
	tp.custom_minimum_size = Vector2(196, 0)
	root.add_child(tp)
	_timer = _label(34)
	_timer.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_timer.text = "00:00.00"
	tp.add_child(_timer)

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

	# lane-race widgets (shown once we know the course is a lane course)
	_to_go = _label(26, Color(1, 1, 1, 0.92), 8)
	_to_go.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_to_go.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_to_go.size = Vector2(300, 36)
	_to_go.position = Vector2(-150, 92)
	_to_go.visible = false
	root.add_child(_to_go)
	_energy = EnergyPanel.new()
	_energy.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_energy.size = Vector2(460, 112)
	_energy.position = Vector2(-230, -132)
	_energy.visible = false
	root.add_child(_energy)
	_map = MiniMap.new()
	_map.manager = manager
	_map.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	_map.size = Vector2(300, 190)
	_map.position = Vector2(-324, -214)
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
	if manager == null or manager.player == null:
		return
	if not _hooked:
		_hook_player()
	var order := manager.standings()
	_pos_big.text = str(order.find(manager.player) + 1)
	_update_tower(order)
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
		_energy.queue_redraw()
		var left := manager.course.length() * (1.0 - manager.progress_of(p))
		_to_go.text = "FİNİŞ" if manager.finish_order.has(p) else "%d m" % int(ceil(left))
		_map.queue_redraw()
		_update_fp_fx(p, delta)
		_update_tips(p, delta)
	_pos_small.text = "/ %d" % manager.runners.size()
	_timer.text = _fmt_time(manager.finish_times.get(manager.player, manager.race_time))   # stops at your finish
	_track.queue_redraw()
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
	_to_go.visible = lane
	if lane:
		_hint.text = "A/D şerit\nShift depar · S yavaşla\nSpace zıpla · Ctrl kay\nE hız patlaması · R geri dön\nC kamera · Esc menü"
		_hint.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
		_hint.position = Vector2(26, -160)   # bottom-left: the top-left belongs to the standings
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


## Standings tower: place, colour, name, gap to the leader in metres (time once finished).
func _update_tower(order: Array) -> void:
	_tower.visible = manager.state == RaceManager.RaceState.RACING and order.size() > 1
	if not _tower.visible:
		return
	var box := _tower.get_child(0) as VBoxContainer
	while _tower_rows.size() < order.size():
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		var place := _label(20, Color.WHITE, 5)
		place.custom_minimum_size = Vector2(24, 0)
		place.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		var sw := ColorRect.new()
		sw.custom_minimum_size = Vector2(6, 20)
		sw.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var name_l := _label(20, Color.WHITE, 5)
		name_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var gap := _label(19, Color(1, 1, 1, 0.8), 5)
		gap.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		for c in [place, sw, name_l, gap]:
			row.add_child(c)
		box.add_child(row)
		_tower_rows.append([place, sw, name_l, gap])
	var length := manager.course.length()
	var lead := manager.progress_of(order[0])
	for i in order.size():
		var r: RunnerBody = order[i]
		var cells: Array = _tower_rows[i]
		var me := r == manager.player
		cells[0].text = str(i + 1)
		cells[1].color = r.get_meta(&"color", Color.WHITE)
		cells[2].text = r.display_name
		cells[2].add_theme_color_override("font_color", ACCENT if me else Color.WHITE)
		if manager.finish_times.has(r):
			cells[3].text = _fmt_time(manager.finish_times[r])
		elif i == 0:
			cells[3].text = "lider"
		else:
			cells[3].text = "+%.1f m" % ((lead - manager.progress_of(r)) * length)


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
	_rivals.left_top = _tower.position.y + _tower.size.y + 30.0 if _tower.visible else 0.0
	_rivals.visible = racing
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


# ------------------------------------------------------------------ energy panel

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

	func _process(delta: float) -> void:
		flash = maxf(flash - delta * 2.0, 0.0)
		gain_flash = maxf(gain_flash - delta * 1.5, 0.0)

	func _draw() -> void:
		var font := get_theme_default_font()
		var bg := StyleBoxFlat.new()
		bg.bg_color = Color(0.06, 0.07, 0.1, 0.72)
		bg.set_corner_radius_all(18)
		draw_style_box(bg, Rect2(Vector2.ZERO, size))
		var x0 := 20.0
		var w := size.x - 40.0
		# stamina
		draw_string(font, Vector2(x0, 26), "DAYANIKLILIK", HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color(1, 1, 1, 0.75))
		var bar := Rect2(x0, 32, w, 14)
		draw_rect(bar, Color(1, 1, 1, 0.12))
		var c := Color(0.35, 0.9, 0.45).lerp(Color(1.0, 0.75, 0.2), smoothstep(0.6, 0.25, stamina))
		if winded:
			c = Color(0.95, 0.25, 0.25) if fmod(Time.get_ticks_msec() / 250.0, 2.0) < 1.0 else Color(0.6, 0.15, 0.15)
		draw_rect(Rect2(bar.position, Vector2(w * stamina, bar.size.y)), c)
		if sprinting:
			draw_string(font, Vector2(x0 + w - 60, 26), "DEPAR", HORIZONTAL_ALIGNMENT_RIGHT, 60, 15, Color(1, 0.85, 0.3))
		elif winded:
			draw_string(font, Vector2(x0 + w - 80, 26), "YORGUN", HORIZONTAL_ALIGNMENT_RIGHT, 80, 15, Color(1, 0.4, 0.4))
		# boost charges
		var label := "HIZ PATLAMASI  [E]"
		if draft > 0.05:
			label += "   rüzgâr arkası"
		draw_string(font, Vector2(x0, 70), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color(1, 1, 1, 0.75))
		var gap := 6.0
		var sw := (w - gap * (segments - 1)) / segments
		for i in segments:
			var r := Rect2(x0 + i * (sw + gap), 76, sw, 12)
			draw_rect(r, Color(1, 1, 1, 0.12))
			var fill := clampf(boost * segments - i, 0.0, 1.0)
			var bc := Color(0.25, 0.8, 1.0) if fill >= 1.0 else Color(0.25, 0.6, 0.85, 0.8)
			bc = bc.lerp(Color.WHITE, maxf(flash, gain_flash) * 0.7)
			draw_rect(Rect2(r.position, Vector2(sw * fill, r.size.y)), bc)
		# lanes
		var lw := 22.0
		var lx := size.x * 0.5 - lanes * (lw + 3.0) * 0.5
		for i in lanes:
			var n := i + 1
			var r := Rect2(lx + i * (lw + 3.0), 94, lw, 12)
			var col := Color(1, 1, 1, 0.18)
			if n == lane:
				col = color
			draw_rect(r, col)
			if n == target_lane and target_lane != lane:
				draw_rect(r.grow(1.5), Color.WHITE, false, 2.0)


# ------------------------------------------------------------------ mini map

class MiniMap:
	extends Control
	var manager: RaceManager
	var _outline := PackedVector3Array()

	func _draw() -> void:
		if manager == null or manager.course == null:
			return
		if _outline.is_empty():
			_outline = manager.course.map_outline()
			if _outline.is_empty():
				return
		var bg := StyleBoxFlat.new()
		bg.bg_color = Color(0.06, 0.07, 0.1, 0.62)
		bg.set_corner_radius_all(22)
		draw_style_box(bg, Rect2(Vector2.ZERO, size))
		var lo := Vector2(INF, INF)
		var hi := Vector2(-INF, -INF)
		for p in _outline:
			lo = lo.min(Vector2(p.x, p.z))
			hi = hi.max(Vector2(p.x, p.z))
		var pad := 22.0
		var k := minf((size.x - 2 * pad) / (hi.x - lo.x), (size.y - 2 * pad) / (hi.y - lo.y))
		var c := (lo + hi) * 0.5
		var to_map := func(p: Vector3) -> Vector2:
			return size * 0.5 + (Vector2(p.x, p.z) - c) * k
		var pts := PackedVector2Array()
		for p in _outline:
			pts.append(to_map.call(p))
		pts.append(pts[0])
		draw_polyline(pts, Color(0.75, 0.25, 0.22, 0.95), 11.0, true)
		draw_polyline(pts, Color(1, 1, 1, 0.25), 1.5, true)
		# finish line
		var f: Vector2 = to_map.call(_outline[0])
		draw_line(f + Vector2(0, -9), f + Vector2(0, 9), Color.WHITE, 3.0)
		for r in manager.runners:
			if r == manager.player:
				continue
			var q: Vector2 = to_map.call(r.global_position)
			draw_circle(q, 6.0, Color(0.03, 0.03, 0.05))
			draw_circle(q, 4.5, r.get_meta(&"color", Color.WHITE))
		if manager.player:
			var q: Vector2 = to_map.call(manager.player.global_position)
			draw_circle(q, 8.5, Color.WHITE)
			draw_circle(q, 6.0, manager.player.get_meta(&"color", Color.WHITE))


# ------------------------------------------------------------------ progress track

class ProgressTrack:
	extends Control
	var manager: RaceManager

	func _draw() -> void:
		if manager == null or manager.course == null:
			return
		var w := size.x
		var y := size.y * 0.5
		var x0 := 26.0
		var x1 := w - 26.0
		draw_style_box(_bg(), Rect2(Vector2.ZERO, size))
		draw_line(Vector2(x0, y), Vector2(x1, y), Color(1, 1, 1, 0.25), 8.0, true)
		# section ticks (checkpoints)
		for cp in manager.course.checkpoints:
			var p := manager.course.progress_of(cp.global_position)
			draw_line(Vector2(lerpf(x0, x1, p), y - 9), Vector2(lerpf(x0, x1, p), y + 9), Color(1, 1, 1, 0.35), 2.0)
		# finish flag (checker)
		for i in 4:
			for j in 4:
				var c := Color.WHITE if (i + j) % 2 == 0 else Color(0.08, 0.08, 0.1)
				draw_rect(Rect2(x1 - 2 + i * 5, y - 12 + j * 6, 5, 6), c)
		var player := manager.player
		var player_x := x0
		for r in manager.runners:
			var x := lerpf(x0, x1, manager.progress_of(r))
			var col: Color = r.get_meta(&"color", Color.WHITE)
			if r == player:
				player_x = x
				continue
			draw_circle(Vector2(x, y), 9.0, Color(0.03, 0.03, 0.05))
			draw_circle(Vector2(x, y), 7.0, col)
		if player:
			draw_line(Vector2(x0, y), Vector2(player_x, y), Color(1.0, 0.78, 0.2, 0.9), 8.0, true)
			draw_circle(Vector2(player_x, y), 13.0, Color.WHITE)
			draw_circle(Vector2(player_x, y), 10.0, player.get_meta(&"color", Color.WHITE))

	func _bg() -> StyleBoxFlat:
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0.06, 0.07, 0.1, 0.72)
		sb.set_corner_radius_all(32)
		return sb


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


## Rivals you cannot see: chevrons at the screen edge for runners alongside or just behind
## (inside = left edge, outside = right edge), with name and gap. In the chase view only the
## ones behind are shown (alongside ones are on screen).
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
			draw_colored_polygon(pts, col)
			draw_polyline(pts, Color(0, 0, 0, col.a * 0.6), 2.0)
			var text := "%s  %+.1f m" % [r.display_name, ds]
			var tw := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 18).x
			var tx := x - side * (w + 8.0) - (tw if side > 0 else 0.0)
			draw_string_outline(font, Vector2(tx, y + 6.0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 18, 5, Color(0, 0, 0, col.a * 0.8))
			draw_string(font, Vector2(tx, y + 6.0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 18, Color(1, 1, 1, col.a))
