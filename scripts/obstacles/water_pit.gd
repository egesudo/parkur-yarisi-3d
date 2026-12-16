class_name WaterPit
extends Area3D
## Steeplechase water jump: 3.66 m long, 0.70 m deep right behind the barrier, the floor
## rising to track level at the far end (the regulation profile). The track collision stays
## flat (the pit floor is not modelled as a hole); instead the water acts on the part of the
## legs that would be under water at that point:
##   * quadratic water drag on the horizontal speed  (RunnerBody.water_drag * depth)
##   * weaker push-off (RunnerBody.water_grip_loss)
## so a short landing deep in the pit costs much more speed than a long jump to its far end.
## Local frame: +Z = running direction, z = 0 at the barrier end, z = LENGTH at the far end.

const LENGTH := 3.66
const DEPTH := 0.70
const SPLASH_SHADER := preload("res://shaders/water.gdshader")

var width := 9.76
var _inside: Array[RunnerBody] = []
var _splash_t := {}            # runner -> seconds until the next footstep splash
var _pmat: ParticleProcessMaterial
var _drop: SphereMesh
var _pool: Array[GPUParticles3D] = []
var _pool_i := 0


func _init() -> void:
	collision_layer = Layers.TRIGGER
	collision_mask = Layers.RUNNER
	monitorable = false
	set_meta(&"obstacle", &"water")


func _ready() -> void:
	var cs := CollisionShape3D.new()
	var b := BoxShape3D.new()
	b.size = Vector3(width, 2.0, LENGTH)
	cs.shape = b
	cs.position = Vector3(0, 1.0, LENGTH * 0.5)
	add_child(cs)
	body_entered.connect(_on_enter)
	body_exited.connect(_on_exit)
	_build_visual()


## water depth at local z (0 at the far end)
func depth_at(local_z: float) -> float:
	return DEPTH * clampf(1.0 - local_z / LENGTH, 0.0, 1.0)


func _on_enter(body: Node) -> void:
	var r := body as RunnerBody
	if r and not _inside.has(r):
		_inside.append(r)
		_splash_t[r] = 0.0
		var vy := -r.linear_velocity.y
		if vy > 2.0:
			_burst(r.global_position, clampf(vy / 8.0, 0.4, 1.0))


func _on_exit(body: Node) -> void:
	var r := body as RunnerBody
	if r:
		_inside.erase(r)
		_splash_t.erase(r)
		r.water_level = 0.0


func _physics_process(delta: float) -> void:
	for r in _inside:
		var lp := to_local(r.global_position)
		r.water_level = depth_at(lp.z)
		r.water_floor = global_position.y
		if r.wet_depth() > 0.02 and r.planar_speed > 1.0:
			_splash_t[r] -= delta
			if _splash_t[r] <= 0.0:
				_splash_t[r] = 0.17
				_burst(r.global_position, 0.35 + r.wet_depth())


## Splashes come from a small pool of particle systems created with the pit, so their
## shaders are compiled while the level loads instead of on the first splash.
func _burst(at: Vector3, strength: float) -> void:
	if _pool.is_empty() or not is_inside_tree():
		return
	var p: GPUParticles3D = _pool[_pool_i]
	_pool_i = (_pool_i + 1) % _pool.size()
	p.position = to_local(at) + Vector3(0, 0.08, 0)
	p.speed_scale = lerpf(0.7, 1.25, clampf(strength, 0.0, 1.0))
	p.restart()
	var sfx := get_node_or_null(^"/root/Sfx")
	if sfx:
		sfx.play(&"splash", at, -8.0 + 6.0 * clampf(strength, 0.0, 1.0), randf_range(0.9, 1.1))


func _build_visual() -> void:
	# water surface (ankle level) with a depth-tinted, rippling shader
	var surf := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(width, LENGTH)
	pm.subdivide_width = 24
	pm.subdivide_depth = 10
	surf.mesh = pm
	surf.position = Vector3(0, 0.06, LENGTH * 0.5)
	var m := ShaderMaterial.new()
	m.shader = SPLASH_SHADER
	m.set_shader_parameter("pit_length", LENGTH)
	surf.material_override = m
	surf.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(surf)
	# white rim around the pit
	var rim_mat := StandardMaterial3D.new()
	rim_mat.albedo_color = Color(0.9, 0.9, 0.88)
	rim_mat.roughness = 0.6
	rim_mat.emission_enabled = true          # black: same shader as the stadium's (see StadiumBuilder._std)
	rim_mat.emission = Color.BLACK
	for sz in [[Vector3(width + 0.2, 0.07, 0.1), Vector3(0, 0.035, LENGTH + 0.05)],
			[Vector3(0.1, 0.07, LENGTH), Vector3(-width * 0.5 - 0.05, 0.035, LENGTH * 0.5)],
			[Vector3(0.1, 0.07, LENGTH), Vector3(width * 0.5 + 0.05, 0.035, LENGTH * 0.5)]]:
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = sz[0]
		mi.mesh = bm
		mi.position = sz[1]
		mi.material_override = rim_mat
		add_child(mi)
	# splash droplets (one-shot bursts, see _burst)
	_pmat = ParticleProcessMaterial.new()
	_pmat.direction = Vector3(0, 1, 0.3)
	_pmat.spread = 40.0
	_pmat.initial_velocity_min = 2.0
	_pmat.initial_velocity_max = 4.5
	_pmat.gravity = Vector3(0, -12.0, 0)
	_pmat.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	_pmat.emission_sphere_radius = 0.15
	_pmat.scale_min = 0.6
	_pmat.scale_max = 1.4
	_drop = SphereMesh.new()
	_drop.radius = 0.035
	_drop.height = 0.07
	_drop.radial_segments = 6
	_drop.rings = 3
	var dm := StandardMaterial3D.new()
	dm.albedo_color = Color(0.85, 0.93, 1.0, 0.8)
	dm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	dm.roughness = 0.1
	_drop.material = dm
	for i in 8:
		var gp := GPUParticles3D.new()
		gp.one_shot = true
		gp.explosiveness = 0.95
		gp.amount = 24
		gp.lifetime = 0.8
		gp.local_coords = false
		gp.process_material = _pmat
		gp.draw_pass_1 = _drop
		gp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		gp.emitting = false
		gp.visibility_aabb = AABB(Vector3(-3, -1, -3), Vector3(6, 5, 6))
		add_child(gp)
		_pool.append(gp)
