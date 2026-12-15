@tool
class_name Course
extends RaceCourse
## Builds the whole obstacle course from modular pieces (visible in the editor too).
##
## The course runs along +Z. A "cursor" walks the centre line of the running surface; each
## section lays track pieces and obstacles at the cursor and records:
##   * checkpoints  (respawn points per section)
##   * waypoints    (centre-line points for the AI, with hints)
##   * start / finish positions (race progress = distance along Z)
##
## Sections: Start -> Spinners -> Pendulum bridge -> Barricades -> Ice slope ->
##           Moving platforms -> Speed pads + booster ramp jump -> Finish (+ podium island)


const LANES := [-4.5, -1.5, 1.5, 4.5]
const WIDE := 14.0
const NARROW := 8.0
const TILE := 10.0

@export var rebuild_now := false:
	set(v):
		if v and is_inside_tree():
			build()
@export var decor_seed := 7
@export var decor_enabled := true

var start_z := 0.0
var finish_z := 0.0
## AI path: { pos: Vector3, width: float, tag: String, node: Node3D (optional) }

var _cursor := Vector3.ZERO
var _rng := RandomNumberGenerator.new()
var _checkpoint_count := 0


func _ready() -> void:
	build()


func build() -> void:
	for c in get_children():
		remove_child(c)
		c.queue_free()
	start_transforms.clear()
	checkpoints.clear()
	waypoints.clear()
	podium_spots.clear()
	lane_offsets = PackedFloat32Array(LANES)
	_checkpoint_count = 0
	_rng.seed = decor_seed
	_cursor = Vector3(0, 0, -10)

	_section_start()
	_section_spinners()
	_section_pendulums()
	_section_barricades()
	_section_ice()
	_section_platforms()
	_section_launch()
	_section_finish()
	if decor_enabled:
		_decorate()
	built.emit()


## 0 at the start line, 1 at the finish line.
func progress_of(pos: Vector3) -> float:
	return clampf((pos.z - start_z) / maxf(finish_z - start_z, 1.0), 0.0, 1.0)


func length() -> float:
	return finish_z - start_z


# =================================================================== sections

func _section_start() -> void:
	_strip("environment/track_wide", 3, WIDE)
	start_z = 0.0
	for i in LANES.size():
		start_transforms.append(Transform3D(Basis(), Vector3(LANES[i], 0.1, 0.0)))
	_prop("environment/gate_start", Transform3D(Basis(), Vector3(0, 0, 8)), PropBuilder.CollisionMode.TRIMESH)
	_label("BAŞLA", Vector3(0, 6.6, 8), Color(1, 1, 1), 160, Basis(Vector3.UP, PI))   # readable from the course side
	for side in [-1, 1]:
		_prop("decor/flag", Transform3D(Basis(), Vector3(side * 6.4, 0, -6)), PropBuilder.CollisionMode.NONE)
		_prop("decor/flag", Transform3D(Basis(), Vector3(side * 6.4, 0, 16)), PropBuilder.CollisionMode.NONE)


func _section_spinners() -> void:
	var z0 := _cursor.z
	_checkpoint(z0 + 1.0)
	_strip("environment/track_wide", 5, WIDE, 0.0, "normal", true, "spinners")
	_spinner(Vector3(0, 0, z0 + 10), "low", 1.25)
	_spinner(Vector3(0, 0, z0 + 25), "high", -1.1)
	_spinner(Vector3(0, 0, z0 + 40), "low", 1.6)


func _section_pendulums() -> void:
	var z0 := _cursor.z
	_checkpoint(z0 + 1.0, NARROW)
	_strip("environment/track_narrow", 5, NARROW, 0.0, "normal", false, "pendulums")
	var y := _cursor.y
	for i in 3:
		var p := Pendulum.new()
		p.name = "Pendulum%d" % i
		p.start_angle_deg = [62.0, -62.0, 20.0][i]
		p.position = Vector3(0, y, z0 + 10 + i * 13)
		add_child(p)


func _section_barricades() -> void:
	var z0 := _cursor.z
	_checkpoint(z0 + 1.0)
	_strip("environment/track_wide", 4, WIDE, 0.0, "normal", true, "barricades")
	var rows := [
		[z0 + 8, [-4.5, 0.0, 4.5]],
		[z0 + 16, [-2.3, 2.3, -6.0, 6.0]],
		[z0 + 24, [-4.5, 0.0, 4.5]],
		[z0 + 32, [-2.3, 2.3]],
	]
	var i := 0
	for row in rows:
		for x in row[1]:
			var b := Barricade.new()
			b.name = "Barricade%d" % i
			b.position = Vector3(x, _cursor.y, row[0])
			add_child(b)
			i += 1


func _section_ice() -> void:
	var z0 := _cursor.z
	_checkpoint(z0 + 1.0)
	_strip("environment/track_ice", 2, WIDE, 12.0, "ice", true, "ice")
	_strip("environment/track_ice", 3, WIDE, 0.0, "ice", true, "ice")
	for i in 4:
		var c := DynamicProp.new()
		c.name = "IceCrate%d" % i
		c.asset_id = "obstacles/crate"
		c.mass = 18.0
		c.surface = "ice"
		c.position = Vector3([-3.5, 3.0, 0.0, -5.5][i], _cursor.y + 0.5, _cursor.z - 22 + i * 5)
		add_child(c)


func _section_platforms() -> void:
	# respawn on the solid ice before the gap
	_checkpoint(_cursor.z - 6.0)
	var y := _cursor.y
	var specs := [
		[4.5, Vector3(4, 0, 0), 4.5, 0.0],
		[12.0, Vector3(0, 1.0, 0), 3.0, 1.6],
		[19.5, Vector3(4, 0, 0), 4.5, PI],
	]
	var z0 := _cursor.z
	for s in specs:
		var mp := MovingPlatform.new()
		mp.name = "Platform%.0f" % s[0]
		mp.move_offset = s[1]
		mp.period = s[2]
		mp.phase = s[3]
		mp.position = Vector3(0, y, z0 + s[0])
		add_child(mp)
		waypoints.append({"pos": Vector3(0, y, z0 + s[0]), "width": 5.0, "tag": "platform", "node": mp})
	_cursor.z = z0 + 24.0


func _section_launch() -> void:
	var z0 := _cursor.z
	_checkpoint(z0 + 1.0)
	_strip("environment/track_wide", 2, WIDE, 0.0, "normal", true, "launch")
	var y := _cursor.y
	# speed pads across the first tile
	for x in [-4.5, 0.0, 4.5]:
		var pad := BoostArea.new()
		pad.asset_id = "environment/speed_pad"
		pad.size = Vector3(4, 1.2, 4)
		pad.forward_speed = 8.0
		pad.position = Vector3(x, y, z0 + 6)
		add_child(pad)
	# funnel rails on the second tile (wide -> narrow)
	var ang := atan2(3.0, TILE)
	for side in [-1, 1]:
		var b := Basis(Vector3.UP, -side * ang)   # converge toward the narrow run-up
		_prop("environment/rail", Transform3D(b, Vector3(side * 5.6, y, z0 + 15)), PropBuilder.CollisionMode.BOX)
	# narrow run-up with the booster ramp at its end
	_strip("environment/track_narrow", 1, NARROW, 0.0, "normal", false, "boost")
	var ramp_z := _cursor.z - 4.0
	_prop("environment/launch_ramp", Transform3D(Basis(), Vector3(0, y, ramp_z)), PropBuilder.CollisionMode.CONVEX)
	var booster := BoostArea.new()
	booster.size = Vector3(8, 3.5, 3)
	booster.forward_speed = 4.0
	booster.up_speed = 4.5
	booster.position = Vector3(0, y + 1.0, ramp_z + 2.0)
	add_child(booster)
	waypoints.append({"pos": Vector3(0, y + 2.5, ramp_z + 4.0), "width": 3.0, "tag": "ramp_top"})
	# the gap the ramp jumps over
	_cursor.z += 8.0
	waypoints.append({"pos": Vector3(0, y, _cursor.z + 3.0), "width": 10.0, "tag": "landing"})


func _section_finish() -> void:
	_checkpoint(_cursor.z + 2.0)
	_strip("environment/track_wide", 3, WIDE, 0.0, "normal", true, "finish")
	finish_z = _cursor.z - 18.0
	var y := _cursor.y
	_prop("environment/gate_finish", Transform3D(Basis(), Vector3(0, y, finish_z)), PropBuilder.CollisionMode.TRIMESH)
	_label("FİNİŞ", Vector3(0, y + 7.1, finish_z), Color(1, 0.95, 0.4), 160, Basis(Vector3.UP, PI))
	if not Engine.is_editor_hint():
		finish_trigger = RaceTrigger.new()
		finish_trigger.name = "FinishLine"
		finish_trigger.is_finish = true
		finish_trigger.size = Vector3(WIDE + 2, 8, 1.5)
		finish_trigger.position = Vector3(0, y, finish_z)
		add_child(finish_trigger)
	# podium on its own floating island beside the finish
	var island := Vector3(32, y - 0.6, finish_z + 6)
	_prop("decor/island", Transform3D(Basis(), island), PropBuilder.CollisionMode.NONE)
	_prop("environment/track_wide", Transform3D(Basis(), island + Vector3(0, 0.6, 0)), PropBuilder.CollisionMode.BOX)
	podium_transform = Transform3D(Basis(Vector3.UP, PI), island + Vector3(0, 0.6, 0))
	_prop("environment/podium", podium_transform, PropBuilder.CollisionMode.TRIMESH)
	for spot in [Vector3(0, 1.5, 0), Vector3(-2.3, 1.0, 0), Vector3(2.3, 0.7, 0)]:
		podium_spots.append(podium_transform * spot)
	for i in 3:
		_label(str(i + 1), podium_transform * (Vector3([0.0, -2.3, 2.3][i], [1.5, 1.0, 0.7][i] * 0.5, 1.12)), Color(0.1, 0.1, 0.12), 96, Basis(Vector3.UP, PI))


# =================================================================== building blocks

## Lays `count` tiles from the cursor, pitched down by `pitch_deg`, and advances the cursor.
func _strip(asset: String, count: int, width: float, pitch_deg := 0.0, surface := "normal", rails := true, tag := "") -> void:
	var b := Basis(Vector3.RIGHT, deg_to_rad(pitch_deg))
	var fwd := b * Vector3(0, 0, 1)
	for i in count:
		var center := _cursor + fwd * (TILE * 0.5)
		var sp := StaticProp.new()
		sp.surface = surface
		sp.collision_mode = PropBuilder.CollisionMode.BOX
		sp.asset_id = asset
		sp.transform = Transform3D(b, center)
		add_child(sp)
		if rails:
			for side in [-1, 1]:
				_prop("environment/rail", Transform3D(b, center + b * Vector3(side * (width * 0.5 + 0.15), 0, 0)), PropBuilder.CollisionMode.BOX)
		waypoints.append({"pos": center, "width": width - 2.0, "tag": tag})
		_cursor += fwd * TILE


func _prop(asset: String, xf: Transform3D, mode: PropBuilder.CollisionMode) -> StaticBody3D:
	var sp := StaticProp.new()
	sp.collision_mode = mode
	sp.asset_id = asset
	sp.transform = xf
	add_child(sp)
	return sp


func _spinner(pos: Vector3, kind: String, speed: float) -> void:
	var s := Spinner.new()
	s.name = "Spinner_%s_%d" % [kind, int(pos.z)]
	s.kind = kind
	s.angular_speed = speed
	s.position = pos
	add_child(s)


func _checkpoint(z: float, width := WIDE) -> void:
	if Engine.is_editor_hint():
		return
	var t := RaceTrigger.new()
	t.name = "Checkpoint%d" % _checkpoint_count
	t.index = _checkpoint_count
	t.size = Vector3(width + 4, 8, 2)
	t.position = Vector3(0, _cursor.y, z)
	t.spawn_origin = Vector3(0, _cursor.y, z)
	if width < WIDE:
		t.lanes = PackedFloat32Array([-2.4, -0.8, 0.8, 2.4])
	add_child(t)
	checkpoints.append(t)
	_checkpoint_count += 1


func _label(text: String, pos: Vector3, color: Color, size := 160, basis := Basis()) -> void:
	var l := Label3D.new()
	l.text = text
	l.font_size = size
	l.outline_size = 24
	l.modulate = color
	l.outline_modulate = Color(0.05, 0.05, 0.08)
	l.pixel_size = 0.01
	l.transform = Transform3D(basis, pos)
	l.shaded = false
	add_child(l)


# =================================================================== decor

func _decorate() -> void:
	var z_end := _cursor.z
	# floating islands with trees along both sides
	var z := -20.0
	while z < z_end + 20.0:
		for side in [-1, 1]:
			if _rng.randf() < 0.75:
				var pos := Vector3(side * _rng.randf_range(24, 46), _rng.randf_range(-14, -4), z + _rng.randf_range(-8, 8))
				var s := _rng.randf_range(0.7, 1.5)
				var island := _decor("decor/island", Transform3D(Basis(Vector3.UP, _rng.randf() * TAU).scaled(Vector3.ONE * s), pos), 260.0)
				for t in _rng.randi_range(1, 3):
					var tp := pos + Vector3(_rng.randf_range(-3, 3) * s, 0.6 * s, _rng.randf_range(-2.5, 2.5) * s)
					_decor("decor/tree", Transform3D(Basis(Vector3.UP, _rng.randf() * TAU).scaled(Vector3.ONE * _rng.randf_range(0.8, 1.3)), tp), 180.0)
				island.set_meta(&"decor", true)
		z += _rng.randf_range(22, 34)
	# clouds above and below
	for i in 40:
		var pos := Vector3(_rng.randf_range(-120, 120), _rng.randf_range(-45, 30), _rng.randf_range(-60, z_end + 80))
		if absf(pos.x) < 20 and pos.y > -15:
			pos.x += signf(pos.x + 0.01) * 30
		var s := _rng.randf_range(1.5, 4.0)
		_decor("decor/cloud", Transform3D(Basis(Vector3.UP, _rng.randf() * TAU).scaled(Vector3(s * 1.4, s * 0.7, s)), pos), 500.0, false)


func _decor(asset: String, xf: Transform3D, vis_range: float, shadows := true) -> Node3D:
	var m := AssetLibrary.instantiate(asset)
	m.transform = xf * m.transform
	add_child(m)
	for gi in m.find_children("*", "GeometryInstance3D", true, false):
		var g := gi as GeometryInstance3D
		g.visibility_range_end = vis_range
		g.visibility_range_end_margin = 20.0
		g.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		if not shadows:
			g.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return m
