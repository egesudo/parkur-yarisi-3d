class_name PauseMenu
extends CanvasLayer
## Esc / P / pad Start: pauses the race. Resume, restart, settings, quit. Works with mouse,
## keyboard and gamepad (focus navigation). Settings write through the Settings autoload and
## apply at once (audio buses, camera sensitivity / shake / FOV / view, graphics preset).

var manager: RaceManager
var _root: Control
var _main: VBoxContainer
var _settings: VBoxContainer
var _resume_btn: Button
var _prev_mouse := Input.MOUSE_MODE_CAPTURED


func _ready() -> void:
	layer = 20
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build()
	_root.visible = false


## Browser: Esc first releases the pointer lock and never reaches the game, so losing the lock
## during the race opens the pause menu instead.
var _had_lock := false


func _process(_delta: float) -> void:
	if not OS.has_feature("web"):
		set_process(false)
		return
	var locked := Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	if _had_lock and not locked and not _root.visible and manager \
			and manager.state == RaceManager.RaceState.RACING:
		toggle()
		_prev_mouse = Input.MOUSE_MODE_CAPTURED      # resume asks for the lock again
	_had_lock = locked


func _unhandled_input(event: InputEvent) -> void:
	if not event.is_action_pressed("pause"):
		return
	if manager and manager.state == RaceManager.RaceState.INTRO:
		return                                     # Esc skips the flyover there
	get_viewport().set_input_as_handled()
	if _root.visible and _settings.visible:
		_show_main()
	else:
		toggle()


func toggle() -> void:
	var open := not _root.visible
	_root.visible = open
	get_tree().paused = open
	if open:
		_prev_mouse = Input.mouse_mode
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		_show_main()
	else:
		Input.mouse_mode = _prev_mouse


func _show_main() -> void:
	_settings.visible = false
	_main.visible = true
	_resume_btn.grab_focus()


func _build() -> void:
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_root)
	var dim := ColorRect.new()
	dim.color = Color(0.02, 0.03, 0.06, 0.62)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.add_child(center)
	var panel := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.07, 0.09, 0.14, 0.94)
	sb.set_corner_radius_all(18)
	sb.set_content_margin_all(28)
	panel.add_theme_stylebox_override("panel", sb)
	panel.custom_minimum_size = Vector2(640, 0)
	center.add_child(panel)
	var stack := VBoxContainer.new()
	panel.add_child(stack)

	_main = VBoxContainer.new()
	_main.add_theme_constant_override("separation", 12)
	stack.add_child(_main)
	_main.add_child(_title("DURAKLATILDI"))
	_resume_btn = _button(_main, "Devam et", toggle)
	_button(_main, "Yeniden başla", func():
		get_tree().paused = false
		get_tree().reload_current_scene())
	if manager and manager.course is StadiumTrack:
		var other := &"mixed" if _cfg().race_mode == &"400h" else &"400h"
		_button(_main, "Yarış: %s" % ("Engelli parkur" if other == &"mixed" else "400 m engelli"), func():
			_cfg().race_mode = other
			get_tree().paused = false
			get_tree().reload_current_scene())
	_button(_main, "Ayarlar", func():
		_main.visible = false
		_settings.visible = true
		(_settings.get_child(1).get_child(1) as Control).grab_focus())
	if not OS.has_feature("web"):               # a browser tab cannot be closed by the game
		_button(_main, "Oyundan çık", func(): get_tree().quit())

	_settings = VBoxContainer.new()
	_settings.add_theme_constant_override("separation", 10)
	_settings.visible = false
	stack.add_child(_settings)
	_settings.add_child(_title("AYARLAR"))
	_slider("Ana ses", "master", 0.0, 1.0, 0.05, true)
	_slider("Efektler", "sfx", 0.0, 1.0, 0.05, true)
	_slider("Seyirci", "crowd", 0.0, 1.0, 0.05, true)
	_slider("Fare hassasiyeti", "mouse", 0.25, 2.5, 0.05, false)
	_slider("Kamera hareketi / sarsıntı", "shake", 0.0, 1.0, 0.05, true)
	_slider("Görüş açısı (FOV)", "fov", 60.0, 90.0, 1.0, false)
	var view := _row("Kamera")
	var vb := OptionButton.new()
	vb.add_item("Birinci şahıs")
	vb.add_item("Takip")
	vb.selected = 0 if _cfg().get_value("first_person") > 0.5 else 1
	vb.item_selected.connect(func(i: int):
		_cfg().set_value("first_person", 1.0 if i == 0 else 0.0)
		var cam := manager.camera if manager else null
		if cam:
			cam.set_mode(FollowCamera.Mode.FIRST_PERSON if i == 0 else FollowCamera.Mode.CHASE, cam.is_on_air()))
	view.add_child(vb)
	var ha := _row("Engel yardımı")
	var hb := OptionButton.new()
	hb.add_item("Açık")
	hb.add_item("Kapalı")
	hb.selected = 0 if _cfg().get_value("hurdle_assist") > 0.5 else 1
	hb.tooltip_text = "Pistte ideal kalkış çizgisi; biraz erken basılan sıçrama ideal noktaya ertelenir"
	hb.item_selected.connect(func(i: int): _cfg().set_value("hurdle_assist", 1.0 if i == 0 else 0.0))
	ha.add_child(hb)
	var pr := _row("Adın / bayrağın")
	var ne := LineEdit.new()
	ne.text = _cfg().player_name
	ne.max_length = GameSettings.NAME_MAX
	ne.custom_minimum_size = Vector2(170, 0)
	var fb := OptionButton.new()
	for code in Flags.CODES:
		fb.add_item("%s  %s" % [code, Flags.NAMES[code]])
	fb.selected = maxi(Flags.CODES.find(_cfg().player_flag), 0)
	var apply_profile := func():
		_cfg().set_profile(ne.text, Flags.CODES[fb.selected])
		var pl: RunnerBody = manager.player if manager else null
		if pl and not manager.all_ai:
			pl.display_name = _cfg().player_name
			pl.set_meta(&"flag", _cfg().player_flag)
	ne.text_submitted.connect(func(_t: String): apply_profile.call())
	ne.focus_exited.connect(apply_profile)
	fb.item_selected.connect(func(_i: int): apply_profile.call())
	pr.add_child(ne)
	pr.add_child(fb)
	var gfx := get_node_or_null(^"/root/Graphics")
	if gfx:
		var q := _row("Grafik kalitesi")
		var ob := OptionButton.new()
		for n in gfx.NAMES:
			ob.add_item(n)
		ob.selected = gfx.quality
		ob.item_selected.connect(func(i: int): gfx.set_quality(i))
		q.add_child(ob)
	_button(_settings, "Geri", _show_main)


func _cfg() -> Node:
	return get_node(^"/root/Settings")


func _title(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", 34)
	l.add_theme_color_override("font_color", Color(1.0, 0.82, 0.3))
	return l


func _button(parent: Control, text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 50)
	b.add_theme_font_size_override("font_size", 24)
	b.pressed.connect(cb)
	parent.add_child(b)
	return b


func _row(text: String) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 14)
	var l := Label.new()
	l.text = text
	l.custom_minimum_size = Vector2(290, 0)
	l.add_theme_font_size_override("font_size", 20)
	h.add_child(l)
	_settings.add_child(h)
	return h


func _slider(text: String, key: String, lo: float, hi: float, step: float, percent: bool) -> void:
	var h := _row(text)
	var s := HSlider.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.value = _cfg().get_value(key)
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.custom_minimum_size = Vector2(200, 24)
	s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(s)
	var v := Label.new()
	v.custom_minimum_size = Vector2(64, 0)
	v.add_theme_font_size_override("font_size", 20)
	var fmt := func(x: float) -> String: return ("%d%%" % roundi(x * 100.0)) if percent else ("%.2f" % x if step < 1.0 else "%d°" % roundi(x))
	v.text = fmt.call(s.value)
	h.add_child(v)
	s.value_changed.connect(func(x: float):
		v.text = fmt.call(x)
		_cfg().set_value(key, x))
