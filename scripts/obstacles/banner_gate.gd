class_name BannerGate
extends Node3D
## Banner gate: a gantry (two posts and a top rail) with a stiff banner hanging from it.
## The banner's lower edge is at `clearance` (1.0 m): a standing runner (1.8 m) hits it at chest
## height and is stopped by the collision (stumble), a sliding runner (0.9 m) passes under.
## A moving gate's banner rides along the rail (AnimatableBody3D, synced to physics), so the
## lanes that are blocked change over time and the banner really pushes a runner it meets.
## Local frame: +Z = running direction, X = across the track (+X = the runner's left),
## origin = ground at the centre of the gantry.

@export var span := 9.76               ## gantry width (posts at both ends)
@export var banner_width := 9.76       ## banner width (< span for a moving banner)
@export var clearance := 1.0
@export var banner_height := 0.8
@export var travel := 0.0              ## m of side-to-side travel (0 = fixed)
@export var period := 3.2              ## s for a full back-and-forth
@export var phase := 0.0
@export var color_a := Color(0.95, 0.30, 0.22)
@export var color_b := Color(1.0, 0.85, 0.25)

const RAIL_Y := 2.55
const BANNER_SHADER := preload("res://shaders/banner.gdshader")

var banner: AnimatableBody3D
var _t := 0.0


func _ready() -> void:
	for sx in [-1.0, 1.0]:
		var post := StaticBody3D.new()
		post.collision_layer = Layers.WORLD
		post.collision_mask = 0
		post.position = Vector3(sx * (span * 0.5 + 0.12), 0, 0)
		var cs := CollisionShape3D.new()
		var cyl := CylinderShape3D.new()
		cyl.radius = 0.06
		cyl.height = 2.7
		cs.shape = cyl
		cs.position.y = 1.35
		post.add_child(cs)
		post.add_child(AssetLibrary.instantiate("stadium/banner_post"))
		add_child(post)
	var rail := MeshInstance3D.new()
	var rm := BoxMesh.new()
	rm.size = Vector3(span + 0.4, 0.12, 0.12)
	rail.mesh = rm
	rail.position = Vector3(0, RAIL_Y, 0)
	var steel := StandardMaterial3D.new()
	steel.albedo_color = Color(0.16, 0.17, 0.2)
	steel.metallic = 0.6
	steel.roughness = 0.4
	rail.material_override = steel
	add_child(rail)

	banner = AnimatableBody3D.new()
	banner.name = "Banner"
	banner.sync_to_physics = true
	banner.collision_layer = Layers.OBSTACLE
	banner.collision_mask = 0
	banner.set_meta(&"ai_action", &"slide")
	banner.set_meta(&"obstacle", &"banner")
	var bs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(banner_width, banner_height, 0.08)
	bs.shape = box
	bs.position = Vector3(0, clearance + banner_height * 0.5, 0)
	banner.add_child(bs)
	var cloth := MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2(banner_width, banner_height)
	q.subdivide_width = 16
	q.subdivide_depth = 4
	cloth.mesh = q
	cloth.position = bs.position
	var m := ShaderMaterial.new()
	m.shader = BANNER_SHADER
	m.set_shader_parameter("color_a", color_a)
	m.set_shader_parameter("color_b", color_b)
	m.set_shader_parameter("width", banner_width)
	cloth.material_override = m
	banner.add_child(cloth)
	# hangers from the rail
	for sx in [-0.42, 0.42]:
		var h := MeshInstance3D.new()
		var hm := BoxMesh.new()
		hm.size = Vector3(0.03, RAIL_Y - clearance - banner_height, 0.03)
		h.mesh = hm
		h.material_override = steel
		h.position = Vector3(sx * banner_width, (RAIL_Y + clearance + banner_height) * 0.5, 0)
		banner.add_child(h)
	for side in [1.0, -1.0]:
		var lbl := Label3D.new()
		lbl.text = "▼  KAY  ▼"
		lbl.font_size = 64
		lbl.pixel_size = 0.006
		lbl.outline_size = 12
		lbl.modulate = Color.WHITE
		lbl.position = bs.position + Vector3(0, 0, -0.06 * side)
		if side < 0.0:
			lbl.rotation.y = 0.0
		else:
			lbl.rotation.y = PI
		banner.add_child(lbl)
	add_child(banner)
	_apply(0.0)


func _physics_process(delta: float) -> void:
	if travel <= 0.0:
		return
	_t += delta
	_apply(_t)


func _apply(t: float) -> void:
	if travel <= 0.0:
		return
	var x := sin(TAU * (t / period + phase)) * travel * 0.5
	banner.position = Vector3(x, 0, 0)


## local X range covered by the banner now, or `ahead` seconds from now (for the AI)
func banner_extent(ahead := 0.0) -> Vector2:
	var c := banner.position.x
	if travel > 0.0 and ahead > 0.0:
		c = sin(TAU * ((_t + ahead) / period + phase)) * travel * 0.5
	return Vector2(c - banner_width * 0.5, c + banner_width * 0.5)
