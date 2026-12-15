class_name AthleteLook
extends Node
## Gives a generated athlete (tools/blender/models_athlete.py) its realistic surface look:
## the flat glTF colour materials are swapped, by name prefix, for the skin / cloth / hair
## shaders, which take their colours from the originals. Sweat and exertion build up from
## the runner's effort and stamina and are pushed to the shaders a few times a second.
## Low graphics quality keeps the original flat materials (cheapest); Medium drops the
## finest detail (pores, knit, sweat beads).

const SKIN := preload("res://shaders/athlete_skin.gdshader")
const CLOTH := preload("res://shaders/athlete_cloth.gdshader")
const HAIR := preload("res://shaders/athlete_hair.gdshader")

## material name prefix -> cloth kind (see athlete_cloth.gdshader)
const CLOTH_KIND := {
	"Kit_": 0, "KitShort_": 0, "Panel_": 0, "Piping_": 2, "Badge_": 2,
	"Sock_": 1, "SockBand_": 1, "Shoe_": 3, "ShoeAccent_": 3,
	"Cloth_": -1,                     # merged kit: colour / kind / roughness per vertex
}
const PUSH_INTERVAL := 0.25
## secondary motion (kept subtle): ponytail spring, leg soft tissue, bib in the wind
const TAIL_FREQ := 2.4                ## Hz
const TAIL_DAMP := 0.32               ## damping ratio
const TAIL_MAX := 0.07                ## m, tip travel
const JIG_AMP := 0.0035               ## m, at sprint speed
const JIG_FREQ := 9.0                 ## Hz
const JIG_DECAY := 0.09               ## s
const BIB_LIFT := 0.006               ## m, at sprint speed

var sweat := 0.22                     ## 0..1, warmed-up athletes start a little damp
var exertion := 0.0                   ## 0..1, flush + vein prominence

var _slots: Array = []                # [MeshInstance3D, surface index, ShaderMaterial]
var _mats: Array[ShaderMaterial] = []
var _effort_time := 0.0
var _push_t := 0.0
var _enabled := false
var _hair: Array[ShaderMaterial] = []
var _legs: Array[ShaderMaterial] = []  # skin + cloth
var _bib: Array[ShaderMaterial] = []
var _tail := Vector3.ZERO
var _tail_v := Vector3.ZERO
var _head_prev := Vector3.INF
var _head_v := Vector3.ZERO
var _jig_t := [9.0, 9.0]
var _jig_amp := [0.0, 0.0]
var _jig_live := false
var _speed := 0.0


## Call once with the instantiated model (any node above the athlete's meshes).
func setup(model: Node) -> void:
	if DisplayServer.get_name() == "headless":
		return                        # nothing is drawn (tests); the dummy renderer rejects overrides
	for mi in model.find_children("*", "MeshInstance3D", true, false):
		var mesh_inst := mi as MeshInstance3D
		if mesh_inst.mesh == null:
			continue
		for i in mesh_inst.mesh.get_surface_count():
			# the low-quality path draws the imported materials: merged kit colours live in the
			# vertex colours (see tools/blender/models_athlete.py _merge_materials)
			var std := mesh_inst.get_active_material(i) as BaseMaterial3D
			if std and (std.resource_name.begins_with("Cloth_") or std.resource_name.begins_with("Skin_")):
				std.vertex_color_use_as_albedo = true
			var sm := _convert(mesh_inst.get_active_material(i))
			if sm != null:
				_slots.append([mesh_inst, i, sm])
				_mats.append(sm)
				if sm.shader == HAIR and not sm.get_shader_parameter("brow"):
					_hair.append(sm)
				elif sm.shader == SKIN or sm.shader == CLOTH:
					_legs.append(sm)
					if sm.shader == CLOTH:
						_bib.append(sm)
	var g := _graphics()
	set_quality(int(g.get("quality")) if g else 2)
	if g and g.has_signal("quality_changed"):
		g.connect("quality_changed", set_quality)


func is_enabled() -> bool:
	return _enabled


func set_quality(q: int) -> void:
	_enabled = q >= 1 and not _slots.is_empty()
	for s in _slots:
		(s[0] as MeshInstance3D).set_surface_override_material(s[1], s[2] if _enabled else null)
	var d := 1.0 if q >= 2 else 0.45
	for m in _mats:
		m.set_shader_parameter("detail", d)


## Fix the look directly (podium, menus, captures).
func set_condition(new_sweat: float, new_exertion: float) -> void:
	sweat = clampf(new_sweat, 0.0, 1.0)
	exertion = clampf(new_exertion, 0.0, 1.0)
	_push()


## Per physics step from RunnerVisual: speed in m/s, stamina 0..1.
func update(delta: float, speed: float, stamina: float) -> void:
	var effort := clampf(speed / 9.0, 0.0, 1.2)
	_effort_time += delta * effort
	var target_sweat := clampf(0.22 + _effort_time / 70.0 + (1.0 - stamina) * 0.3, 0.0, 1.0)
	# sweat comes on over seconds and dries over minutes
	sweat = move_toward(sweat, target_sweat, delta * (0.05 if target_sweat > sweat else 0.004))
	var target_ex := clampf(effort * 0.55 + (1.0 - stamina) * 0.5, 0.0, 1.0)
	exertion = lerpf(exertion, target_ex, 1.0 - exp(-0.5 * delta))
	_push_t -= delta
	if _push_t <= 0.0:
		_push_t = PUSH_INTERVAL
		_push()


## A foot came down (side 0 left, 1 right): the thigh and calf bellies give and spring back.
func strike(side: int, speed: float) -> void:
	_jig_t[side] = 0.0
	_jig_amp[side] = JIG_AMP * clampf(speed / 9.0, 0.25, 1.15)


## Per step from RunnerVisual: head position in the world and the skeleton's basis (the
## shaders work in the skeleton's space).
func update_motion(delta: float, head: Vector3, basis: Basis, speed: float) -> void:
	if not _enabled or delta <= 0.0:
		return
	_speed = speed
	# ponytail: a damped spring hanging from the head, pushed by the head's acceleration
	# and trailing back a little in the running wind
	if _head_prev.x == INF or head.distance_to(_head_prev) > 0.5:
		_head_v = Vector3.INF                      # first step or a respawn: no fake kick
	elif not _hair.is_empty():
		var v := (head - _head_prev) / delta
		if _head_v.x == INF:
			_head_v = v
		var acc := (basis.inverse() * ((v - _head_v) / delta)).limit_length(60.0)
		_head_v = v
		var w := TAU * TAIL_FREQ
		var rest := Vector3(0.0, 0.012, -0.03) * clampf(speed / 9.0, 0.0, 1.0)
		var f := -w * w * (_tail - rest) - 2.0 * TAIL_DAMP * w * _tail_v - acc * 0.5
		_tail_v += f * delta
		_tail = (_tail + _tail_v * delta).limit_length(TAIL_MAX)
		_tail_v = _tail_v.limit_length(3.0)
		for m in _hair:
			m.set_shader_parameter("swing", _tail)
	_head_prev = head
	# soft tissue
	var j := Vector2.ZERO
	for s in 2:
		_jig_t[s] += delta
		var t: float = _jig_t[s]
		if t < 6.0 * JIG_DECAY:
			j[s] = _jig_amp[s] * exp(-t / JIG_DECAY) * cos(TAU * JIG_FREQ * t)
	if j != Vector2.ZERO or _jig_live:
		_jig_live = j != Vector2.ZERO
		for m in _legs:
			m.set_shader_parameter("jiggle", j)


func _push() -> void:
	if not _enabled:
		return
	var lift := BIB_LIFT * clampf(_speed / 9.0, 0.0, 1.0) ** 2
	for m in _bib:
		m.set_shader_parameter("flutter", lift)
	for m in _mats:
		m.set_shader_parameter("sweat", sweat)
		if m.shader == SKIN:
			m.set_shader_parameter("exertion", exertion)


func _convert(src: Material) -> ShaderMaterial:
	var std := src as BaseMaterial3D
	if std == null:
		return null
	var n := std.resource_name
	var sm := ShaderMaterial.new()
	if n.begins_with("Skin_"):
		sm.shader = SKIN
	elif n.begins_with("Hair_") or n.begins_with("Brow_"):
		sm.shader = HAIR
		sm.set_shader_parameter("brow", n.begins_with("Brow_"))
	else:
		var kind := -1
		for prefix in CLOTH_KIND:
			if n.begins_with(prefix):
				kind = CLOTH_KIND[prefix]
				break
		if kind < 0:
			return null
		sm.shader = CLOTH
		sm.set_shader_parameter("kind", kind)
		sm.set_shader_parameter("base_metallic", std.metallic)
	sm.resource_name = n
	sm.set_shader_parameter("base_color", std.albedo_color)
	sm.set_shader_parameter("base_roughness", std.roughness)
	sm.set_shader_parameter("sweat", sweat)
	return sm


func _graphics() -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	return tree.root.get_node_or_null("Graphics") if tree else null
