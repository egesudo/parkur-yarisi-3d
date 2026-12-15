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

var sweat := 0.22                     ## 0..1, warmed-up athletes start a little damp
var exertion := 0.0                   ## 0..1, flush + vein prominence

var _slots: Array = []                # [MeshInstance3D, surface index, ShaderMaterial]
var _mats: Array[ShaderMaterial] = []
var _effort_time := 0.0
var _push_t := 0.0
var _enabled := false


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


func _push() -> void:
	if not _enabled:
		return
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
