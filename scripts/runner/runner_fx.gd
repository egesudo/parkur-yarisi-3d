class_name RunnerFX
extends Node3D
## Feedback for one runner: footsteps (sound by surface) and dust kicked up from the track at
## each real foot contact of the animated model (RunnerVisual.foot_strike; a stride estimate
## for models without feet), puffs on take-off and hard landings, and the sounds of the runner's events (jump take-off, landing, stumble, boost).
## Pure presentation: it only listens to RunnerBody, never changes it.

var body: RunnerBody
var _stride := 0.0
var _dust: Array[CPUParticles3D] = []    # one-shot puffs, used in turn (each lives ~0.5 s)
var _dust_i := 0
var _sfx: Node
var _is_player := false
var _visual: RunnerVisual
var _prev_speed := 0.0
var _accel := 0.0


func setup(r: RunnerBody, is_player: bool) -> void:
	body = r
	_is_player = is_player


func _ready() -> void:
	_sfx = get_node_or_null(^"/root/Sfx")
	var gfx := get_node_or_null(^"/root/Graphics")
	if gfx == null or gfx.quality > 0:
		for i in 4:
			var p := make_dust()
			add_child(p)
			_dust.append(p)
	for c in body.get_children():
		if c is RunnerVisual:
			_visual = c
	if _visual and _visual.has_foot_contacts():
		_visual.foot_strike.connect(_on_foot_strike)
	else:
		_visual = null
	body.jumped.connect(func():
		_play(&"step", -4.0, 0.8)
		if _on_track():
			_puff(body.global_position, 1.3))
	body.landed.connect(func(v: float):
		if v > 2.5:
			_play(&"step", minf(-8.0 + v, 2.0), 0.7)
			if _on_track():
				_puff(body.global_position, clampf(v / 4.0, 0.8, 2.0)))
	body.stumbled.connect(func(s: float): _play(&"thud", -6.0 + s * 6.0, randf_range(0.9, 1.1)))
	body.boost_fired.connect(func(): _play(&"boost", -2.0 if _is_player else -8.0, 1.0))
	if _is_player:
		body.obstacle_passed.connect(func(_k, clean: bool):
			if clean and _sfx:
				_sfx.play(&"chime", null, -14.0, randf_range(0.98, 1.04)))


func _physics_process(delta: float) -> void:
	if body == null:
		return
	global_position = body.global_position
	_accel = lerpf(_accel, (body.planar_speed - _prev_speed) / maxf(delta, 1e-4), 0.2)
	_prev_speed = body.planar_speed
	if _visual:
		return                       # steps come from the model's real foot contacts
	var moving := body.is_grounded and body.state == RunnerBody.State.GROUNDED and body.planar_speed > 1.5
	if not moving:
		_stride = 0.0
		return
	# no rigged feet: one foot strike per step length (~1.0 m jogging .. 2.4 m sprinting)
	_stride += body.planar_speed * delta
	var stride_len := clampf(0.6 + 0.16 * body.planar_speed, 1.0, 2.4)
	if _stride >= stride_len:
		_stride -= stride_len
		_step_sound()
		if _on_track() and body.planar_speed > 5.0:
			_puff(body.global_position, 1.0)


func _on_foot_strike(pos: Vector3, _side: int) -> void:
	_step_sound()
	if _on_track() and body.wet_depth() <= 0.0:
		# the push-off throws more rubber crumb: hard accelerations (the start) and top speed
		var k := clampf(body.planar_speed / 10.0, 0.3, 1.0) + clampf(_accel / 6.0, 0.0, 0.8)
		_puff(pos, k)


func _step_sound() -> void:
	var id := &"step"
	if body.wet_depth() > 0.0:
		id = &"step_water"
	elif body.ground_surface == &"wood":
		id = &"step_wood"
	var vol := -10.0 + clampf(body.planar_speed - 6.0, 0.0, 4.0) if _is_player else -16.0
	_play(id, vol, randf_range(0.88, 1.12))


## a small puff of track dust at `pos`, thrown backwards; `k` ~ 0.3 (jog) .. 2 (hard landing)
func _puff(pos: Vector3, k: float) -> void:
	if _dust.is_empty():
		return
	var p := _dust[_dust_i]
	_dust_i = (_dust_i + 1) % _dust.size()
	var back := -body.facing if body.facing.length() > 0.01 else Vector3.BACK
	back.y = 0.0
	back = back.normalized()
	p.global_transform = Transform3D(Basis.looking_at(back), pos + Vector3(0, 0.03, 0))
	p.amount = clampi(int(7 * k), 4, 14)
	p.initial_velocity_min = 0.3 + 0.5 * k
	p.initial_velocity_max = 0.6 + 1.0 * k
	p.restart()


func _play(id: StringName, vol: float, pitch: float) -> void:
	if _sfx:
		_sfx.play(id, global_position + Vector3.UP * 0.1, vol, pitch)


func _on_track() -> bool:
	return body.ground_surface == &"normal"


## One dust puff emitter (also used by ShaderWarmup to compile its shader up front).
static func make_dust() -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.amount = 8
	p.lifetime = 0.55
	p.one_shot = true
	p.explosiveness = 0.85
	p.emitting = false
	p.local_coords = false
	p.top_level = true
	var q := QuadMesh.new()
	q.size = Vector2(0.2, 0.2)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.vertex_color_use_as_albedo = true
	m.albedo_color = Color(0.88, 0.66, 0.56)          # dry rubber crumb, lighter than the track
	# soft round puff instead of a hard square
	var tex := GradientTexture2D.new()
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(1.0, 0.5)
	tex.width = 32
	tex.height = 32
	var rg := Gradient.new()
	rg.set_color(0, Color(1, 1, 1, 1))
	rg.set_color(1, Color(1, 1, 1, 0))
	tex.gradient = rg
	m.albedo_texture = tex
	q.material = m
	p.mesh = q
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	p.emission_sphere_radius = 0.06
	p.direction = Vector3(0, 0.8, -1)                 # local -Z = backwards (set per puff)
	p.spread = 35.0
	p.initial_velocity_min = 0.4
	p.initial_velocity_max = 0.9
	p.gravity = Vector3(0, -1.5, 0)
	p.damping_min = 1.5
	p.damping_max = 2.5
	p.scale_amount_min = 0.5
	p.scale_amount_max = 1.0
	var sc := Curve.new()
	sc.max_value = 2.0
	sc.add_point(Vector2(0, 0.5))
	sc.add_point(Vector2(1, 1.6))
	p.scale_amount_curve = sc
	var g := Gradient.new()
	g.set_color(0, Color(1, 1, 1, 0.4))
	g.set_color(1, Color(1, 1, 1, 0.0))
	p.color_ramp = g
	return p
