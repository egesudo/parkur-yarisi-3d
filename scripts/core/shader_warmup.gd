class_name ShaderWarmup
extends CanvasLayer
## Loading screen that compiles every scene shader before the race is shown, one per frame.
## WebGL compiles a shader the first time it is drawn, and in a browser on Windows each one takes
## seconds (ANGLE -> Direct3D). Drawn together in the first frame they froze the page for well
## over a minute ("page unresponsive"), and shaders first seen later stalled the race. Here each
## distinct material is drawn once, small, in front of a temporary camera behind the cover.
## Only on the Compatibility renderer (browser); Forward+ has its own pipeline cache.

signal finished

## Athlete models whose materials should be compiled too (they are spawned after the menu).
var characters: PackedStringArray = []

var _hidden: Array[GeometryInstance3D] = []
var _holder: Node3D
var _bar: ProgressBar
var _label: Label


static func wanted() -> bool:
	return DisplayServer.get_name() != "headless" \
		and RenderingServer.get_current_rendering_method() == "gl_compatibility"


## The materials a mesh is drawn with (surface overrides, then the mesh's own).
static func materials_of(g: GeometryInstance3D) -> Array[Material]:
	var mats: Array[Material] = []
	if g.material_override:
		mats.append(g.material_override)
	elif g is MeshInstance3D and (g as MeshInstance3D).mesh:
		var mi := g as MeshInstance3D
		for i in mi.mesh.get_surface_count():
			mats.append(mi.get_active_material(i))
	elif g is MultiMeshInstance3D and (g as MultiMeshInstance3D).multimesh \
			and (g as MultiMeshInstance3D).multimesh.mesh:
		var mm := (g as MultiMeshInstance3D).multimesh.mesh
		for i in mm.get_surface_count():
			mats.append(mm.surface_get_material(i))
	else:
		var pm: Mesh = g.get(&"draw_pass_1") if g is GPUParticles3D else g.get(&"mesh") if g is CPUParticles3D else null
		if pm:
			for i in pm.get_surface_count():
				mats.append(pm.surface_get_material(i))
	return mats


## Materials that make the same shader (on the same kind of node) share a key.
static func material_key(g: GeometryInstance3D, m: Material) -> String:
	return g.get_class() + " | " + _mat_key(m)


static func _mat_key(m: Material) -> String:
	if m == null:
		return "default"
	if m is ShaderMaterial:
		var sh := (m as ShaderMaterial).shader
		return sh.resource_path.get_file() if sh and sh.resource_path != "" else "shader:%d" % m.get_instance_id()
	var b := m as BaseMaterial3D
	if b == null:
		return m.get_class()
	var f: PackedStringArray = ["std"]          # the features that change the generated shader
	for t in [BaseMaterial3D.TEXTURE_ALBEDO, BaseMaterial3D.TEXTURE_NORMAL, BaseMaterial3D.TEXTURE_ROUGHNESS,
			BaseMaterial3D.TEXTURE_METALLIC, BaseMaterial3D.TEXTURE_EMISSION, BaseMaterial3D.TEXTURE_AMBIENT_OCCLUSION]:
		if b.get_texture(t):
			f.append("tex%d" % t)
	if b.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
		f.append("alpha%d" % b.transparency)
	if b.shading_mode != BaseMaterial3D.SHADING_MODE_PER_PIXEL:
		f.append("shade%d" % b.shading_mode)
	if b.vertex_color_use_as_albedo:
		f.append("vcol")
	if b.emission_enabled:
		f.append("emis")
	if b.cull_mode != BaseMaterial3D.CULL_BACK:
		f.append("cull%d" % b.cull_mode)
	if b.billboard_mode != BaseMaterial3D.BILLBOARD_DISABLED:
		f.append("bb%d" % b.billboard_mode)
	if b.uv1_triplanar:
		f.append("tri")
	if b.no_depth_test:
		f.append("nodepth")
	if b.rim_enabled or b.clearcoat_enabled or b.anisotropy_enabled:
		f.append("extra")
	return ",".join(f)


func _ready() -> void:
	layer = 100
	process_mode = Node.PROCESS_MODE_ALWAYS
	var bg := ColorRect.new()
	bg.color = Color(0.05, 0.06, 0.08)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	var box := VBoxContainer.new()
	box.set_anchors_preset(Control.PRESET_CENTER)
	box.custom_minimum_size = Vector2(420, 0)
	box.position = -box.custom_minimum_size * 0.5
	box.grow_horizontal = Control.GROW_DIRECTION_BOTH
	box.grow_vertical = Control.GROW_DIRECTION_BOTH
	box.add_theme_constant_override(&"separation", 12)
	bg.add_child(box)
	_label = Label.new()
	_label.text = "STADYUM HAZIRLANIYOR"
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_label.add_theme_font_size_override(&"font_size", 26)
	box.add_child(_label)
	_bar = ProgressBar.new()
	_bar.custom_minimum_size = Vector2(420, 14)
	_bar.show_percentage = false
	box.add_child(_bar)
	get_viewport().disable_3d = true        # nothing 3D is drawn (compiled) until it is our turn
	_run.call_deferred()


func _run() -> void:
	var tree := get_tree()
	await tree.process_frame                # level builders and deferred setup finish first
	await tree.process_frame
	var vp := get_viewport()
	for n in tree.root.find_children("*", "GeometryInstance3D", true, false):
		var g := n as GeometryInstance3D
		if g.is_visible_in_tree():
			g.visible = false
			_hidden.append(g)
	_holder = Node3D.new()
	_holder.name = "ShaderWarmup3D"
	tree.root.add_child(_holder)
	tree.node_added.connect(_on_node_added)
	var cam := Camera3D.new()
	cam.position = Vector3(0, 400, 0)       # far above the level, its shadow falls on nothing
	_holder.add_child(cam)
	var prev := vp.get_camera_3d()
	cam.make_current()
	var sources: Array[GeometryInstance3D] = _hidden.duplicate()
	for id in characters:                   # athletes: their look swaps in the skin/cloth/hair shaders
		var model := AssetLibrary.instantiate(id)
		model.visible = false
		_holder.add_child(model)
		var look := AthleteLook.new()
		model.add_child(look)
		look.setup(model)
		for n in model.find_children("*", "GeometryInstance3D", true, false):
			sources.append(n as GeometryInstance3D)
	var dust := RunnerFX.make_dust()        # runners' footstep dust (they spawn after this)
	dust.top_level = false
	_holder.add_child(dust)
	sources.append(dust)
	var lines := ColorRect.new()            # the player's speed lines (HUD), drawn under the cover
	lines.size = Vector2(8, 8)
	lines.material = ShaderMaterial.new()
	(lines.material as ShaderMaterial).shader = load("res://shaders/speed_lines.gdshader")
	add_child(lines)
	move_child(lines, 0)
	var todo: Array = []                    # [node to copy, material to draw it with], one per shader
	var seen := {}
	for g in sources:
		var mats := materials_of(g)
		if mats.is_empty():
			mats.append(null)
		for m in mats:
			var k := material_key(g, m)
			if not seen.has(k):
				seen[k] = true
				todo.append([g, m])
	vp.disable_3d = false
	_bar.max_value = todo.size()
	var t0 := Time.get_ticks_usec()
	var costs: Array = []
	var trace := PerfProbe.args().has("perf")   # name each one first: a hang shows which
	for i in todo.size():
		var t := Time.get_ticks_usec()
		if trace:
			print("[warmup] %d/%d %s  (%s)" % [i + 1, todo.size(), material_key(todo[i][0], todo[i][1]), todo[i][0].name])
		var d := (todo[i][0] as Node).duplicate(0) as GeometryInstance3D  # no script: only drawn
		d.visible = true
		if todo[i][1] != null and not d is Label3D and not d is SpriteBase3D:
			d.material_override = todo[i][1]  # one shader per frame keeps every frame short
		_holder.add_child(d)
		var aabb := d.get_aabb()
		var s := 1.5 / maxf(aabb.get_longest_axis_size(), 0.001)
		d.global_transform = cam.global_transform * Transform3D(Basis.from_scale(Vector3.ONE * s), Vector3(0, 0, -3)) \
			* Transform3D(Basis.IDENTITY, -aabb.get_center())
		if d is GPUParticles3D or d is CPUParticles3D:   # idle emitters draw nothing: start them
			d.set(&"one_shot", false)
			d.set(&"preprocess", 0.3)
			d.set(&"emitting", true)
		# colour pass and shadow pass in separate frames: each is a program of its own, and one
		# frame compiling both took up to 17 s in Chrome
		var casts := d.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		if casts:
			d.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		await tree.process_frame            # drawn (and compiled) at the end of the last frame
		if casts:
			d.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
			await tree.process_frame
		if d is GPUParticles3D or d is CPUParticles3D:
			await tree.process_frame
		d.queue_free()
		_bar.value = i + 1
		costs.append([(Time.get_ticks_usec() - t) / 1000.0, "%s  (%s)" % [material_key(todo[i][0], todo[i][1]), todo[i][0].name]])
	print("[warmup] %d shaders in %.1f s" % [todo.size(), (Time.get_ticks_usec() - t0) / 1e6])
	if PerfProbe.args().has("perf"):          # the costly ones, for the perf log
		costs.sort_custom(func(a, b): return a[0] > b[0])
		for c in costs:
			print("[warmup] %6.0f ms  %s" % c)
	await tree.process_frame
	tree.node_added.disconnect(_on_node_added)
	for g in _hidden:
		if is_instance_valid(g):
			g.visible = true
	_holder.queue_free()
	if is_instance_valid(prev):
		prev.make_current()
	finished.emit()
	queue_free()


func _on_node_added(n: Node) -> void:
	if n is GeometryInstance3D and not _holder.is_ancestor_of(n):
		var g := n as GeometryInstance3D
		if g.visible:
			g.visible = false
			_hidden.append(g)
