class_name ModeMenu
extends CanvasLayer
## Start screen: pick the race before the runners walk out. Shown once per session (restarts and
## mode changes from the pause menu go straight to the race). The stadium stays visible behind
## it, seen from the home straight.

signal chosen(mode: StringName)

const MODES := [
	[&"mixed", "ENGELLİ PARKUR", "Ortak start · kulvar değiştir · bariyer, su, sağlık topları, pankartlar"],
	[&"400h", "400 M ENGELLİ", "Kademeli start · kendi kulvarında 10 engel (0,914 m) · kulvar değişimi yok"],
]

static var shown := false

var course: RaceCourse
var _cam: Camera3D
var _t := 0.0
var _from: Vector3
var _look: Vector3


## true the first time a real (windowed, player) race starts in the stadium
static func should_show(mgr: RaceManager) -> bool:
	return not shown and not mgr.all_ai and mgr.course is StadiumTrack \
			and DisplayServer.get_name() != "headless"


func _ready() -> void:
	shown = true
	layer = 15
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	var shots: Array = course.intro_shots()
	if not shots.is_empty():
		_cam = Camera3D.new()
		_cam.fov = 62.0
		add_sibling.call_deferred(_cam)
		_from = shots[-1][0]                  # low on the track, looking back at the start
		_look = shots[-1][1]
		_cam.ready.connect(func():
			_cam.look_at_from_position(_from, _look)
			_cam.make_current())
	_build()


func _process(delta: float) -> void:
	_t += delta
	if _cam and _cam.is_inside_tree():
		# a slow drift so the stadium feels alive behind the menu
		_cam.look_at_from_position(_from + Vector3(sin(_t * 0.08) * 6.0, 0.0, 0.0), _look)


func _build() -> void:
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(root)
	var shade := ColorRect.new()
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	shade.color = Color(0.02, 0.03, 0.08, 0.35)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(shade)
	var box := VBoxContainer.new()
	box.set_anchors_preset(Control.PRESET_CENTER_LEFT)
	box.position = Vector2(70, -230)
	box.add_theme_constant_override("separation", 16)
	root.add_child(box)
	var title := Label.new()
	title.text = "PARKUR YARIŞI"
	title.add_theme_font_override("font", RaceHUD.italic())
	title.add_theme_font_size_override("font_size", 64)
	title.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	title.add_theme_constant_override("outline_size", 10)
	box.add_child(title)
	var sub := Label.new()
	sub.text = "Yarışı seç"
	sub.add_theme_font_size_override("font_size", 24)
	sub.add_theme_color_override("font_color", Color(1, 1, 1, 0.85))
	box.add_child(sub)
	var first: Button
	for m in MODES:
		var b := _card(m[1], m[2])
		b.pressed.connect(_pick.bind(m[0]))
		box.add_child(b)
		if first == null:
			first = b
	var hint := Label.new()
	hint.text = "Yukarı / aşağı: seç  ·  Enter: başla  ·  Mod, duraklatma menüsünden de değiştirilebilir"
	hint.add_theme_font_size_override("font_size", 16)
	hint.add_theme_color_override("font_color", Color(1, 1, 1, 0.6))
	box.add_child(hint)
	first.grab_focus.call_deferred()


func _card(title: String, desc: String) -> Button:
	var b := Button.new()
	b.custom_minimum_size = Vector2(560, 104)
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.text = ""
	for st in ["normal", "hover", "focus", "pressed"]:
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0.03, 0.06, 0.16, 0.86) if st == "normal" else Color(0.08, 0.30, 0.78, 0.92)
		sb.border_color = RaceHUD.ACCENT if st == "focus" else Color(1, 1, 1, 0.12)
		sb.set_border_width_all(3 if st == "focus" else 1)
		sb.border_width_left = 10
		sb.skew = Vector2(0.18, 0)
		b.add_theme_stylebox_override(st, sb)
	var t := Label.new()
	t.text = title
	t.position = Vector2(34, 12)
	t.add_theme_font_override("font", RaceHUD.italic())
	t.add_theme_font_size_override("font_size", 36)
	t.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(t)
	var d := Label.new()
	d.text = desc
	d.position = Vector2(30, 62)
	d.add_theme_font_size_override("font_size", 17)
	d.add_theme_color_override("font_color", Color(1, 1, 1, 0.82))
	d.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(d)
	return b


func _pick(mode: StringName) -> void:
	if _cam:
		_cam.queue_free()
	if not OS.has_feature("web"):
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	chosen.emit(mode)
	queue_free()
