class_name AthleteLook
extends Node
## Gives a generated athlete (tools/blender/models_athlete.py) its realistic surface look:
## the flat glTF colour materials are swapped, by name prefix, for the skin / cloth / hair
## shaders, which take their colours from the originals. Sweat and exertion build up from
## the runner's effort and stamina and are pushed to the shaders a few times a second.
## Low graphics quality keeps the original flat materials (cheapest); Medium drops the
## finest detail (pores, knit, sweat beads).
## Textured athletes (MakeHuman CC0 bodies, registry "look" file) use their own shaders at every
## quality level; the level only scales their detail (Low: no pores / knit / seams, one hair shell).

const SKIN := preload("res://shaders/athlete_skin.gdshader")
const CLOTH := preload("res://shaders/athlete_cloth.gdshader")
const HAIR := preload("res://shaders/athlete_hair.gdshader")
const TEX_SKIN := preload("res://shaders/athlete_tex_skin.gdshader")
const TEX_CLOTH := preload("res://shaders/athlete_tex_cloth.gdshader")
const TEX_HAIR := preload("res://shaders/athlete_tex_hair.gdshader")
const ANATOMY_PATH := "res://assets/models/characters/tex/anatomy_normal.png"   ## shared by every textured athlete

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
var _textured := false                ## MakeHuman-based model with a look file


## Call once with the instantiated model (any node above the athlete's meshes).
func setup(model: Node) -> void:
	if DisplayServer.get_name() == "headless":
		return                        # nothing is drawn (tests); the dummy renderer rejects overrides
	var data := _look_data(model)
	if not data.is_empty():
		_setup_textured(model, data)
	else:
		_setup_generated(model)
	var g := _graphics()
	set_quality(int(g.get("quality")) if g else 2)
	if g and g.has_signal("quality_changed"):
		g.connect("quality_changed", set_quality)


func _setup_generated(model: Node) -> void:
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


## The look file of a textured athlete, or {} (then the generated model's path is used).
static func _look_data(model: Node) -> Dictionary:
	var id := str(model.get_meta("asset_id", ""))
	if id.is_empty() or not AssetLibrary.is_custom(id):
		return {}                     # the generated fallback was loaded
	var path := str(AssetLibrary.get_entry(id).get("look", ""))
	if path.is_empty() or not FileAccess.file_exists(path):
		return {}
	var d = JSON.parse_string(FileAccess.get_file_as_string(path))
	return d if d is Dictionary else {}


func _setup_textured(model: Node, look: Dictionary) -> void:
	_textured = true
	var hc_a: Array = look.get("hair_col", [0.1, 0.07, 0.05])
	var hc := Color(hc_a[0], hc_a[1], hc_a[2])
	for mi in model.find_children("*", "MeshInstance3D", true, false):
		var mesh_inst := mi as MeshInstance3D
		if mesh_inst.mesh == null:
			continue
		for i in mesh_inst.mesh.get_surface_count():
			var std := mesh_inst.mesh.surface_get_material(i) as BaseMaterial3D
			if std == null:
				continue
			var n := std.resource_name
			if n.begins_with("Lash_") or n.begins_with("Eye_"):
				var d := std.duplicate() as StandardMaterial3D
				d.vertex_color_use_as_albedo = false
				if n.begins_with("Lash_"):
					d.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
					d.cull_mode = BaseMaterial3D.CULL_DISABLED
				else:                 # wet cornea
					d.roughness = 0.05
					d.metallic_specular = 0.75
					if _web_light():
						# same shader variant as the lashes: one compile less (~12 s on a first web visit)
						d.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
						d.cull_mode = BaseMaterial3D.CULL_DISABLED
					else:
						d.clearcoat_enabled = true
						d.clearcoat = 1.0
						d.clearcoat_roughness = 0.02
					var et: Array = look.get("eye_tint", [1, 1, 1])
					d.albedo_color = Color(et[0], et[1], et[2])
				mesh_inst.set_surface_override_material(i, d)
				continue
			var sm := ShaderMaterial.new()
			sm.resource_name = n
			if n.begins_with("SkinTex_"):
				sm.shader = TEX_SKIN
				sm.set_shader_parameter("albedo_tex", std.albedo_texture)
				var t: Array = look.get("tint", [1, 1, 1])
				sm.set_shader_parameter("tint", Color(t[0], t[1], t[2]))
				sm.set_shader_parameter("hair_color", hc)
				sm.set_shader_parameter("stubble", float(look.get("stubble", 0.0)))
				sm.set_shader_parameter("hair_density", 0.85 if look.get("hair_mode", "") == "buzz" else 1.0)
				if ResourceLoader.exists(ANATOMY_PATH):
					sm.set_shader_parameter("anatomy_normal", load(ANATOMY_PATH))
				sm.set_shader_parameter("definition", float(look.get("definition", 0.8)))
			elif n.begins_with("HairShell_"):
				sm.shader = TEX_HAIR
				sm.set_shader_parameter("mode", 1)
				sm.set_shader_parameter("hair_color", hc)
				sm.set_shader_parameter("curl", 1.0 if float(look.get("hlen", 1.0)) > 1.5 else 0.0)
			elif n.begins_with("Cloth_"):
				sm.shader = TEX_CLOTH
				for k in ["kit", "kit_short", "panel", "piping", "badge", "sock"]:
					var c: Array = look.get(k, [0.5, 0.5, 0.5])
					sm.set_shader_parameter("c_" + ("short" if k == "kit_short" else k), Color(c[0], c[1], c[2]))
				sm.set_shader_parameter("style", maxi(0, ["side", "band", "split", "stripe"].find(look.get("style", "side"))))
				sm.set_shader_parameter("body_k", float(look.get("k", 1.0)))
				_bib.append(sm)
			elif n.begins_with("ShoeTex_"):
				sm.shader = TEX_HAIR
				sm.set_shader_parameter("mode", 2)
				sm.set_shader_parameter("tex", std.albedo_texture)
				var sc: Array = look.get("shoe", [0.32, 0.36, 0.44])
				var ac: Array = look.get("shoe_accent", [0.92, 0.92, 0.94])
				sm.set_shader_parameter("shoe", Color(sc[0], sc[1], sc[2]))
				sm.set_shader_parameter("accent", Color(ac[0], ac[1], ac[2]))
			elif n.begins_with("HairTex_") or n.begins_with("BrowTex_"):
				var brow := n.begins_with("BrowTex_")
				sm.shader = TEX_HAIR
				sm.set_shader_parameter("tex", std.albedo_texture)
				sm.set_shader_parameter("hair_color", hc * (0.8 if brow else 1.0))
				sm.set_shader_parameter("mean_lum", float(look.get("brow_lum" if brow else "hair_lum", 0.2)))
				if not brow:
					_hair.append(sm)
			else:
				continue
			sm.set_shader_parameter("sweat", sweat)
			_slots.append([mesh_inst, i, sm])
			_mats.append(sm)


## Web renderer: drop material features that would each cost another shader compile.
static func _web_light() -> bool:
	return RenderingServer.get_current_rendering_method() == "gl_compatibility"


func is_enabled() -> bool:
	return _enabled


func set_quality(q: int) -> void:
	_enabled = (q >= 1 or _textured) and not _slots.is_empty()
	for s in _slots:
		(s[0] as MeshInstance3D).set_surface_override_material(s[1], s[2] if _enabled else null)
	var d := 1.0 if q >= 2 else (0.45 if q == 1 else 0.0)
	for m in _mats:
		m.set_shader_parameter("detail", d)


## Fix the look directly (podium, menus, captures).
func set_condition(new_sweat: float, new_exertion: float) -> void:
	sweat = clampf(new_sweat, 0.0, 1.0)
	exertion = clampf(new_exertion, 0.0, 1.0)
	_push()


## Per frame from RunnerVisual: speed in m/s, stamina 0..1.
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


## Per frame from RunnerVisual: head position in the world and the skeleton's basis (the
## shaders work in the skeleton's space).
func update_motion(delta: float, head: Vector3, basis: Basis, speed: float) -> void:
	if not _enabled or delta <= 0.0:
		return
	_speed = speed
	# ponytail: a damped spring hanging from the head, pushed by the head's acceleration
	# and trailing back a little in the running wind
	if _head_prev.x == INF or head.distance_to(_head_prev) > maxf(0.5, 25.0 * delta):
		_head_v = Vector3.INF                      # first step or a respawn: no fake kick
	elif not _hair.is_empty():
		var v := (head - _head_prev) / delta
		if _head_v.x == INF:
			_head_v = v
		var acc := (basis.inverse() * ((v - _head_v) / delta)).limit_length(60.0)
		_head_v = v
		var w := TAU * TAIL_FREQ
		var rest := Vector3(0.0, 0.012, -0.03) * clampf(speed / 9.0, 0.0, 1.0)
		var steps := clampi(ceili(delta * 60.0), 1, 6)     # slow frames: the spring in small steps
		var h := delta / steps
		for i in steps:
			var f := -w * w * (_tail - rest) - 2.0 * TAIL_DAMP * w * _tail_v - acc * 0.5
			_tail_v += f * h
			_tail = (_tail + _tail_v * h).limit_length(TAIL_MAX)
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
		if m.shader == SKIN or m.shader == TEX_SKIN:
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
