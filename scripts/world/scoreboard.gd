class_name Scoreboard
extends Node3D
## Stadium video board: the frame model plus a screen showing live standings
## (rendered by a SubViewport into the screen material). Reads the RaceManager in the
## "race_manager" group; shows a title card when there is no race.

const SCREEN_SIZE := Vector2(16.0, 7.0)
const SCREEN_CENTRE := Vector3(0, 14.5, 0.36)

var _vp: SubViewport
var _rows: Array[Label] = []
var _clock: Label
var _timer := 0.0


func _ready() -> void:
	add_child(AssetLibrary.instantiate("stadium/scoreboard"))
	_vp = SubViewport.new()
	_vp.size = Vector2i(1024, 448)
	# redrawn only when the text changes (_refresh): the board changes 4 times a second at most
	_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	add_child(_vp)
	var bg := ColorRect.new()
	bg.color = Color(0.02, 0.04, 0.10)
	bg.size = Vector2(1024, 448)
	_vp.add_child(bg)
	var title := Label.new()
	title.text = "OLYMPIC RUSH"
	title.position = Vector2(40, 18)
	title.add_theme_font_size_override("font_size", 64)
	title.add_theme_color_override("font_color", Color(1.0, 0.78, 0.2))
	_vp.add_child(title)
	_clock = Label.new()
	_clock.position = Vector2(700, 26)
	_clock.size = Vector2(290, 60)
	_clock.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_clock.add_theme_font_size_override("font_size", 52)
	_clock.add_theme_color_override("font_color", Color(1, 1, 1))
	_vp.add_child(_clock)
	for i in 4:
		var l := Label.new()
		l.position = Vector2(60, 120 + i * 78)
		l.add_theme_font_size_override("font_size", 54)
		l.add_theme_color_override("font_color", Color(0.9, 0.95, 1.0))
		_vp.add_child(l)
		_rows.append(l)
	var screen := MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = SCREEN_SIZE
	screen.mesh = q
	screen.position = SCREEN_CENTRE
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_texture = _vp.get_texture()
	screen.material_override = m
	screen.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(screen)
	_refresh()


func _process(delta: float) -> void:
	_timer -= delta
	if _timer <= 0.0:
		_timer = 0.25
		_refresh()


func _refresh() -> void:
	var mgr := get_tree().get_first_node_in_group(&"race_manager") if is_inside_tree() else null
	var texts: PackedStringArray = []
	if mgr == null or mgr.runners.is_empty():
		texts = ["", "400 m", "Engelli Koşu", "", ""]
	else:
		texts.append("%.1f" % mgr.race_time)
		var order: Array = mgr.standings()
		for i in _rows.size():
			texts.append(("%d.  %s" % [i + 1, order[i].display_name]) if i < order.size() else "")
	var labels: Array[Label] = [_clock]
	labels.append_array(_rows)
	var changed := false
	for i in labels.size():
		if labels[i].text != texts[i]:
			labels[i].text = texts[i]
			changed = true
	if changed:
		_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
