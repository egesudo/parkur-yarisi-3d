class_name StadiumBuilder
extends RefCounted
## Builds the stadium around a StadiumTrack from the track's own maths: every swept piece
## (track surface, kerb, LED ribbon, stands, roof) follows the oval exactly.
##
## Sweep convention: a 2D profile of (w, y) points, w = metres outward from a base offset d,
## ordered so the visible side is on the LEFT of the direction of travel in (w, y) (inner/low ->
## outer/high for the stands). Normal of a segment e = (-e.y, e.x) in (w, y).

## track, infield, stands and ad ribbon share one shader (a browser compiles each lit shader for
## seconds); each material picks its branch with the "part" parameter
const SURFACE_SHADER := preload("res://shaders/stadium_surface.gdshader")
const CROWD_SHADER := preload("res://shaders/crowd.gdshader")
const FLAG_SHADER := preload("res://shaders/flag.gdshader")

# stands layout (metres)
const LOWER_ROWS := 20
const UPPER_ROWS := 16
const ROW_DEPTH := 0.8
const LOWER_RISE := 0.42
const UPPER_RISE := 0.55
const FRONT_WALL := 1.6
const CONCOURSE := 2.4
const UPPER_WALL := 2.6
const ROOF_OVERHANG := 22.0             ## how far the roof reaches in from the back of the stands
const CROWD_SPACING := 0.62
## fraction of instanced fans drawn per quality preset (the stands shader fills the rest)
const CROWD_FRACTION := [0.15, 0.35, 0.52, 1.0]       ## upper rows (GPU-bound share)
const CROWD_FRONT_FRACTION := [0.35, 0.55, 0.65, 1.0] ## first CROWD_FRONT_ROWS rows


static func build(track: StadiumTrack, with_crowd: bool) -> void:
	var root := Node3D.new()
	root.name = "Stadium"
	track.add_child(root)
	_track_surface(track, root)
	_infield(track, root)
	_kerb(track, root)
	var stands := _stands(track, root)
	_roof(track, root, stands)
	_ad_ribbon(track, root)
	_outer_ground(root)
	_field_props(track)
	_scoreboard(track, root)
	_flags(track, root, stands)
	if with_crowd:
		_crowd(track, root)


# =================================================================== sweep

## s samples: bends finely, straights in one step (closed loop: last == first + total)
static func _samples(track: StadiumTrack, bend_steps: int) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var c := track.bend_length()
	var L := track.straight
	for i in bend_steps:
		out.append(c * i / bend_steps)
	out.append(c)
	for i in range(1, bend_steps):
		out.append(c + L + c * i / bend_steps)
	out.append(2.0 * c + L)
	out.append(track.total())
	return out


## Returns an ArrayMesh. colors[j] = vertex colour of profile segment j.
## uv_track = true: UV = (s, d) (track shaders); else UV = (arc length at that radius, profile length)
static func sweep(track: StadiumTrack, base_d: float, profile: PackedVector2Array, colors: Array,
		bend_steps := 48, uv_track := false) -> ArrayMesh:
	var ss := _samples(track, bend_steps)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var np := profile.size()
	# arc length per profile vertex along the path
	var arc := []
	for j in np:
		var a := PackedFloat32Array([0.0])
		for i in range(1, ss.size()):
			a.append(a[i - 1] + track.point(ss[i], base_d + profile[j].x).distance_to(track.point(ss[i - 1], base_d + profile[j].x)))
		arc.append(a)
	var plen := PackedFloat32Array([0.0])
	for j in range(1, np):
		plen.append(plen[j - 1] + profile[j].distance_to(profile[j - 1]))
	for j in np - 1:
		var e := (profile[j + 1] - profile[j]).normalized()
		var n2 := Vector2(-e.y, e.x)
		var col: Color = colors[j] if j < colors.size() else Color.BLACK
		for i in ss.size() - 1:
			var quad := []
			for corner in [[i, j], [i + 1, j], [i + 1, j + 1], [i, j + 1]]:
				var si: float = ss[corner[0]]
				var pj: Vector2 = profile[corner[1]]
				var out := track.outward(si)
				var v := track.point(si, base_d + pj.x) + Vector3(0, pj.y, 0)
				var nrm := (out * n2.x + Vector3.UP * n2.y).normalized()
				var uv := Vector2(si, base_d + pj.x) if uv_track else Vector2(arc[corner[1]][corner[0]], plen[corner[1]])
				quad.append([v, nrm, uv])
			for k in [0, 1, 2, 0, 2, 3]:
				st.set_color(col)
				st.set_normal(quad[k][1])
				st.set_uv(quad[k][2])
				st.add_vertex(quad[k][0])
	st.index()
	return st.commit()


static func _mi(parent: Node3D, name: String, mesh: Mesh, mat: Material, shadows := true) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = name
	mi.mesh = mesh
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi


static func _std(color: Color, rough := 0.8, metal := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = rough
	m.metallic = metal
	# black emission: no light added, but the same shader as the emissive floodlights (one shader
	# less for the browser to compile)
	m.emission_enabled = true
	m.emission = Color.BLACK
	return m


# =================================================================== pieces

static func _track_surface(track: StadiumTrack, root: Node3D) -> void:
	var prof := PackedVector2Array([Vector2(0, 0.0), Vector2(track.stand_d() + 0.2, 0.0)])
	var mesh := sweep(track, 0.0, prof, [Color.WHITE], 128, true)
	var mat := ShaderMaterial.new()
	mat.shader = SURFACE_SHADER
	mat.set_shader_parameter("part", 0)
	mat.set_shader_parameter("lane_width", track.lane_width)
	mat.set_shader_parameter("lanes", track.lane_count)
	mat.set_shader_parameter("total", track.total())
	_mi(root, "TrackSurface", mesh, mat, false)
	# lane numbers just past the finish line, lying flat, readable for runners coming in
	for lane in range(1, track.lane_count + 1):
		var lbl := Label3D.new()
		lbl.text = str(lane)
		lbl.font_size = 220
		lbl.pixel_size = 0.004
		lbl.modulate = Color(0.97, 0.97, 0.95)
		lbl.outline_size = 0
		var f := track.frame(track.total() - 3.0, track.lane_centre(lane))
		# flat on the ground (front = up), top of the digit pointing along the running direction,
		# so it reads correctly for a runner coming in to the finish
		var t := f.basis.z
		lbl.transform = Transform3D(Basis(t.cross(Vector3.UP), t, Vector3.UP), f.origin + Vector3(0, 0.012, 0))
		root.add_child(lbl)


static func _infield(track: StadiumTrack, root: Node3D) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var r := track.kerb_radius - 0.02
	var hl := track.straight * 0.5
	var y := 0.005
	var tri := func(a: Vector3, b: Vector3, c: Vector3):
		for v in [a, b, c]:
			st.set_normal(Vector3.UP)
			st.add_vertex(v)
	# centre rectangle (clockwise from above = front face up)
	var a := Vector3(-hl, y, -r)
	var b := Vector3(hl, y, -r)
	var c := Vector3(hl, y, r)
	var d := Vector3(-hl, y, r)
	tri.call(a, b, c)
	tri.call(a, c, d)
	# half discs at both ends
	var n := 48
	for side in [1.0, -1.0]:
		var ctr := Vector3(hl * side, y, 0)
		for i in n:
			var p0: float = PI * i / n
			var p1: float = PI * (i + 1) / n
			var v0: Vector3 = ctr + Vector3(side * r * sin(p0), 0, side * r * cos(p0))
			var v1: Vector3 = ctr + Vector3(side * r * sin(p1), 0, side * r * cos(p1))
			tri.call(ctr, v1, v0)
	var mesh := st.commit()
	var mat := ShaderMaterial.new()
	mat.shader = SURFACE_SHADER
	mat.set_shader_parameter("part", 1)
	mat.set_shader_parameter("grass_half", Vector2(hl, track.kerb_radius - 3.0))
	_mi(root, "Infield", mesh, mat, false)


static func _kerb(track: StadiumTrack, root: Node3D) -> void:
	var prof := PackedVector2Array([Vector2(-0.07, 0.0), Vector2(-0.07, 0.05), Vector2(0.0, 0.05), Vector2(0.0, 0.0)])
	var mesh := sweep(track, 0.0, prof, [Color.WHITE, Color.WHITE, Color.WHITE], 96)
	_mi(root, "Kerb", mesh, _std(Color(0.86, 0.87, 0.89), 0.35, 0.7), false)


## returns layout info for the roof / flags / crowd
static func _stands(track: StadiumTrack, root: Node3D) -> Dictionary:
	var prof := PackedVector2Array()
	var cols := []
	var seat := Color(1, 0, 0)
	var conc := Color(0, 0, 0)
	var w := 0.0
	var y := 0.0
	var rows := []                       # [w_centre, y] of every seating row (for the crowd)
	prof.append(Vector2(w, y))
	y += FRONT_WALL
	prof.append(Vector2(w, y)); cols.append(conc)
	for r in LOWER_ROWS:
		w += ROW_DEPTH
		prof.append(Vector2(w, y)); cols.append(seat)
		rows.append(Vector2(w - ROW_DEPTH * 0.5, y))
		y += LOWER_RISE
		prof.append(Vector2(w, y)); cols.append(seat)
	w += CONCOURSE
	prof.append(Vector2(w, y)); cols.append(conc)
	y += UPPER_WALL
	prof.append(Vector2(w, y)); cols.append(conc)
	for r in UPPER_ROWS:
		w += ROW_DEPTH
		prof.append(Vector2(w, y)); cols.append(seat)
		rows.append(Vector2(w - ROW_DEPTH * 0.5, y))
		y += UPPER_RISE
		prof.append(Vector2(w, y)); cols.append(seat)
	var top := Vector2(w, y)
	y += 3.0
	prof.append(Vector2(w, y)); cols.append(conc)            # back wall above the last row
	w += 0.6
	prof.append(Vector2(w, y)); cols.append(conc)            # parapet top
	prof.append(Vector2(w, 0.0)); cols.append(conc)          # outer facade
	var mesh := sweep(track, track.stand_d(), prof, cols, 40)
	var mat := ShaderMaterial.new()
	mat.shader = SURFACE_SHADER
	mat.set_shader_parameter("part", 2)
	_mi(root, "Stands", mesh, mat, true)
	return {"rows": rows, "top": top, "back_w": w, "back_y": y}


static func _roof(track: StadiumTrack, root: Node3D, stands: Dictionary) -> void:
	var back_w: float = stands.back_w
	var back_y: float = stands.back_y
	var w_in := back_w - ROOF_OVERHANG
	var y_in := back_y + 4.0
	var y_out := back_y + 6.5
	var prof := PackedVector2Array([Vector2(w_in, y_in), Vector2(back_w + 1.0, y_out),
		Vector2(back_w + 1.0, y_out - 0.8), Vector2(w_in, y_in - 0.6), Vector2(w_in, y_in)])
	var c := Color.WHITE
	var mesh := sweep(track, track.stand_d(), prof, [c, c, c, c], 40)
	_mi(root, "Roof", mesh, _std(Color(0.80, 0.82, 0.86), 0.45, 0.5), true)
	# floodlight strip along the inner edge (underside)
	var lp := PackedVector2Array([Vector2(w_in + 0.2, y_in - 0.6), Vector2(w_in + 1.2, y_in - 0.55),
		Vector2(w_in + 1.2, y_in - 0.85), Vector2(w_in + 0.2, y_in - 0.9), Vector2(w_in + 0.2, y_in - 0.6)])
	var lm := sweep(track, track.stand_d(), lp, [c, c, c, c], 40)
	var light := StandardMaterial3D.new()
	light.albedo_color = Color(0.9, 0.92, 0.95)
	light.emission_enabled = true
	light.emission = Color(1.0, 0.97, 0.9)
	light.emission_energy_multiplier = 2.5
	_mi(root, "Floodlights", lm, light, false)
	# columns holding the roof at the back of the stands
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	var col_mesh := BoxMesh.new()
	var top_y: float = stands.top.y
	var h := y_out - top_y
	col_mesh.size = Vector3(0.6, h, 0.6)
	mm.mesh = col_mesh
	var spots := []
	var s := 0.0
	while s < track.total():
		spots.append(s)
		s += 18.0
	mm.instance_count = spots.size()
	for i in spots.size():
		var p := track.point(spots[i], track.stand_d() + back_w - 0.3)
		mm.set_instance_transform(i, Transform3D(Basis(), p + Vector3(0, top_y + h * 0.5, 0)))
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "RoofColumns"
	mmi.multimesh = mm
	mmi.material_override = _std(Color(0.7, 0.72, 0.76), 0.4, 0.7)
	root.add_child(mmi)


static func _ad_ribbon(track: StadiumTrack, root: Node3D) -> void:
	var d := track.ad_d()
	# slogan texture rendered once from UI controls
	var vp := SubViewport.new()
	vp.name = "AdTexture"
	vp.size = Vector2i(2048, 72)
	vp.transparent_bg = false
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	var bg := ColorRect.new()
	bg.color = Color(0.03, 0.06, 0.16)
	bg.size = Vector2(2048, 72)
	vp.add_child(bg)
	var row := HBoxContainer.new()
	row.size = Vector2(2048, 72)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 90)
	var words := [["OLYMPIC RUSH", Color(1.0, 0.78, 0.2)], ["KOŞ!", Color(1, 1, 1)],
		["HIZ • RİTİM • GÜÇ", Color(0.4, 0.85, 1.0)], ["RUSH ARENA", Color(1.0, 0.35, 0.35)]]
	for wd in words:
		var l := Label.new()
		l.text = wd[0]
		l.add_theme_font_size_override("font_size", 50)
		l.add_theme_color_override("font_color", wd[1])
		row.add_child(l)
	vp.add_child(row)
	root.add_child(vp)
	var front := sweep(track, d, PackedVector2Array([Vector2(0, 0.05), Vector2(0, 1.0)]), [Color.WHITE], 64)
	var mat := ShaderMaterial.new()
	mat.shader = SURFACE_SHADER
	mat.set_shader_parameter("part", 3)
	mat.set_shader_parameter("slogans", vp.get_texture())
	_mi(root, "AdRibbon", front, mat, false)
	var back := sweep(track, d, PackedVector2Array([Vector2(0, 1.0), Vector2(0.18, 1.0), Vector2(0.18, 0.0)]),
		[Color.WHITE, Color.WHITE], 64)
	_mi(root, "AdRibbonBack", back, _std(Color(0.12, 0.13, 0.15), 0.6), true)
	# the ribbon is a wall: runners cannot leave the track outward
	var body := StaticBody3D.new()
	body.name = "AdRibbonCollision"
	body.collision_layer = Layers.WORLD
	body.collision_mask = 0
	var cs := CollisionShape3D.new()
	cs.shape = front.create_trimesh_shape()
	body.add_child(cs)
	root.add_child(body)


static func _outer_ground(root: Node3D) -> void:
	var pm := PlaneMesh.new()
	pm.size = Vector2(900, 900)
	_mi(root, "OuterGround", pm, _std(Color(0.30, 0.34, 0.30), 0.95), false).position.y = -0.03


static func _field_props(track: StadiumTrack) -> void:
	var hl := track.straight * 0.5
	var r := track.kerb_radius
	VisRange.apply(track.decor("stadium/vault_mat", Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(hl + r * 0.45, 0, -10))), VisRange.PROP)
	VisRange.apply(track.decor("stadium/highjump", Transform3D(Basis(Vector3.UP, -PI * 0.5), Vector3(-hl - r * 0.42, 0, -8))), VisRange.PROP)
	VisRange.apply(track.decor("stadium/discus_cage", Transform3D(Basis(Vector3.UP, PI), Vector3(-hl - r * 0.5, 0, 14))), VisRange.PROP * 1.3)
	# a rack of hurdles waiting on the infield by the back straight
	var rack: Array[Transform3D] = []
	for i in 6:
		rack.append(Transform3D(Basis(Vector3.UP, PI), Vector3(-15.0 + i * 1.5, 0, -r + 4.0)))
	for n in HurdleBatch.make(rack, VisRange.PROP):
		track.add_child(n)


static func _scoreboard(track: StadiumTrack, root: Node3D) -> void:
	var s := track.bend_length() * 1.5 + track.straight      # middle of bend 2 (west end)
	var out := track.outward(s)
	var p := track.point(s, track.stand_d() + 9.0) + Vector3(0, 6.0, 0)
	var basis := Basis(Vector3.UP.cross(-out), Vector3.UP, -out)       # +Z (screen side) faces the field
	var board := Scoreboard.new()
	board.name = "Scoreboard"
	board.transform = Transform3D(basis, p)
	root.add_child(board)


static func _flags(track: StadiumTrack, root: Node3D, stands: Dictionary) -> void:
	var back_w: float = stands.back_w
	var w := back_w - ROOF_OVERHANG + 1.5
	var y: float = stands.back_y + 4.0 + 0.25
	var cloth := PlaneMesh.new()
	cloth.size = Vector2(1.8, 1.2)
	cloth.subdivide_width = 8
	cloth.orientation = PlaneMesh.FACE_Z
	cloth.center_offset = Vector3(0.9, 0, 0)          # UV.x = 0 at the pole
	var pole := CylinderMesh.new()
	pole.top_radius = 0.03
	pole.bottom_radius = 0.04
	pole.height = 3.2
	var spots := []
	var s := 0.0
	while s < track.total():
		spots.append(s)
		s += 7.0
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var palette := [Color(0.85, 0.12, 0.15), Color(0.10, 0.30, 0.75), Color(0.05, 0.55, 0.25),
		Color(0.98, 0.80, 0.10), Color(0.08, 0.08, 0.10), Color(0.95, 0.45, 0.08), Color(0.45, 0.75, 0.95)]
	var flag_mat := ShaderMaterial.new()
	flag_mat.shader = FLAG_SHADER
	var pole_mat := _std(Color(0.85, 0.86, 0.88), 0.3, 0.8)
	# sectors of ~50 m of stand: the far side's flags (a few pixels, animated cloth) fade out
	const SECTORS := 8
	var per := ceili(spots.size() / float(SECTORS))
	for sec in SECTORS:
		var ids := range(sec * per, mini((sec + 1) * per, spots.size()))
		if ids.is_empty():
			continue
		var mm_cloth := MultiMesh.new()
		mm_cloth.transform_format = MultiMesh.TRANSFORM_3D
		mm_cloth.use_colors = true
		mm_cloth.use_custom_data = true
		mm_cloth.mesh = cloth
		mm_cloth.instance_count = ids.size()
		var mm_pole := MultiMesh.new()
		mm_pole.transform_format = MultiMesh.TRANSFORM_3D
		mm_pole.mesh = pole
		mm_pole.instance_count = ids.size()
		for k in ids.size():
			var i: int = ids[k]
			var base := track.point(spots[i], track.stand_d() + w) + Vector3(0, y, 0)
			mm_pole.set_instance_transform(k, Transform3D(Basis(), base + Vector3(0, 1.6, 0)))
			var t := track.tangent(spots[i])
			mm_cloth.set_instance_transform(k, Transform3D(Basis(t, Vector3.UP, t.cross(Vector3.UP)), base + Vector3(0, 2.55, 0)))
			var c1: Color = palette[rng.randi() % palette.size()]
			var c2: Color = palette[rng.randi() % palette.size()]
			mm_cloth.set_instance_color(k, c1)
			mm_cloth.set_instance_custom_data(k, Color(c2.r, c2.g, c2.b, rng.randf()))
		var a := MultiMeshInstance3D.new()
		a.name = "Flags%d" % sec
		a.multimesh = mm_cloth
		a.material_override = flag_mat
		a.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(a)
		var b := MultiMeshInstance3D.new()
		b.name = "FlagPoles%d" % sec
		b.multimesh = mm_pole
		b.material_override = pole_mat
		b.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(b)
		VisRange.apply(a, 170.0)
		VisRange.apply(b, 150.0)


## Spectators on every seating row: the baked human (CrowdData) instanced per stand sector.
## Each sector has a front band (first CROWD_FRONT_ROWS rows: full detail up close) and the
## rest; each band is drawn by one MultiMesh per LOD, switched by visibility ranges
## (CROWD_LOD per quality preset). CrowdDirector makes the sectors react to the race.
const CROWD_SECTORS := 32
const CROWD_CHUNK := 4      ## sectors per MultiMesh: every draw call is expensive on WebGL (ANGLE)
const CROWD_FRONT_ROWS := 4
const CROWD_LOD := [Vector2(0, 0), Vector2(0, 40), Vector2(34, 58), Vector2(45, 85)]   ## LOD0->1, LOD1->2 (m)
const CROWD_TEAMS := [Color(0.80, 0.10, 0.12), Color(0.10, 0.28, 0.72), Color(0.95, 0.78, 0.10),
	Color(0.05, 0.50, 0.25), Color(0.95, 0.45, 0.08), Color(0.92, 0.92, 0.94)]
const CROWD_CASUAL := [Color(0.92, 0.92, 0.92), Color(0.08, 0.08, 0.09), Color(0.40, 0.40, 0.42),
	Color(0.12, 0.16, 0.32), Color(0.55, 0.12, 0.14), Color(0.25, 0.40, 0.22), Color(0.70, 0.62, 0.45),
	Color(0.35, 0.55, 0.75), Color(0.85, 0.55, 0.60)]

static var crowd_enabled := true           ## off: empty stands (performance A/B captures)

static func _crowd(track: StadiumTrack, root: Node3D) -> void:
	if DisplayServer.get_name() == "headless" or not crowd_enabled:
		return
	var data := CrowdData.load_all()
	if data.is_empty():
		return
	var stands_rows: Array = _stand_rows()
	var rng := RandomNumberGenerator.new()
	rng.seed = 23
	var total := track.total()
	var bands := []                          # [sector][band] -> list of [row, xf, custom, colour]
	var teams := []
	for i in CROWD_SECTORS:
		bands.append([[], []])
		teams.append([CROWD_TEAMS[rng.randi() % CROWD_TEAMS.size()], CROWD_TEAMS[rng.randi() % CROWD_TEAMS.size()]])
	for r in stands_rows.size():
		var row: Vector2 = stands_rows[r]
		var d := track.stand_d() + row.x
		# walk the row at its own radius with a fixed seat pitch
		var s := 0.0
		var prev := track.point(0.0, d)
		var acc := 0.0
		while s < total:
			s += 0.25
			var p := track.point(s, d)
			acc += p.distance_to(prev)
			prev = p
			if acc < CROWD_SPACING:
				continue
			acc = 0.0
			if rng.randf() < 0.1:
				continue                     # an empty seat
			var sector := clampi(int(s / total * CROWD_SECTORS), 0, CROWD_SECTORS - 1)
			var out := track.outward(s)
			var z := -out                    # fans face the field (model front = +Z)
			var basis := Basis(Vector3.UP.cross(z), Vector3.UP, z).rotated(Vector3.UP, rng.randf_range(-0.25, 0.25))
			var fem := rng.randf() < 0.45
			var h := rng.randf_range(0.93, 1.06) * (0.95 if fem else 1.0)
			var w := rng.randf_range(0.95, 1.08)
			var jitter := track.tangent(s) * rng.randf_range(-0.08, 0.08)
			var xf := Transform3D(basis.scaled(Vector3(w, h, w)), p + jitter + Vector3(0, row.y, 0))
			var hk := rng.randf()
			var hair: int = (2 if hk < 0.45 else (3 if hk < 0.7 else (4 if hk < 0.85 else 1))) if fem \
				else (1 if hk < 0.5 else (0 if hk < 0.62 else (4 if hk < 0.72 else 2)))
			if rng.randf() < 0.18:
				hair = 5 if rng.randf() < 0.7 else 6           # cap / beanie
			var fan := rng.randf() < 0.4
			var top: int = rng.randi() % 4 if not fem else [0, 1, 2, 3, 0][rng.randi() % 5]
			var scarf := fan and rng.randf() < 0.35
			var colour: Color = teams[sector][rng.randi() % 2] if fan else CROWD_CASUAL[rng.randi() % CROWD_CASUAL.size()]
			colour.a = rng.randf()
			var build := pow(rng.randf(), 1.6) * 0.49
			var custom := Color(rng.randf(), pow(rng.randf(), 1.3), float(hair + 8 * top + (32 if scarf else 0) + 64 * sector),
				build + (0.5 if fem else 0.0))
			bands[sector][0 if r < CROWD_FRONT_ROWS else 1].append([r, xf, custom, colour])
	var director := CrowdDirector.new()
	director.name = "CrowdDirector"
	director.track = track
	root.add_child(director)
	director.setup(CROWD_SECTORS, data.materials)
	for sec in CROWD_SECTORS:
		director.add_sector((sec + 0.5) / CROWD_SECTORS * total)
	var lod_nodes := []                      # [MultiMeshInstance3D, lod, band]
	for chunk in CROWD_SECTORS / CROWD_CHUNK:
		for band in 2:
			var list: Array = []
			for sec in range(chunk * CROWD_CHUNK, (chunk + 1) * CROWD_CHUNK):
				list.append_array(bands[sec][band])
			if list.is_empty():
				continue
			# front rows first: lower quality presets keep the rows nearest the track
			list.sort_custom(func(a, b): return a[0] < b[0])
			for lod in ([0, 1, 2] if band == 0 else [1, 2]):
				var mm := MultiMesh.new()
				mm.transform_format = MultiMesh.TRANSFORM_3D
				mm.use_colors = true
				mm.use_custom_data = true
				mm.mesh = data.meshes[lod]
				mm.instance_count = list.size()
				for i in list.size():
					mm.set_instance_transform(i, list[i][1])
					mm.set_instance_custom_data(i, list[i][2])
					mm.set_instance_color(i, list[i][3])
				var mmi := MultiMeshInstance3D.new()
				mmi.name = "Crowd%d_%d_%d" % [chunk, band, lod]
				mmi.multimesh = mm
				mmi.material_override = data.materials[lod]
				mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				mmi.extra_cull_margin = 1.0              # standing up / arms in the air
				root.add_child(mmi)
				lod_nodes.append([mmi, lod, band])
	var apply_quality := func(level: int):
		var q := clampi(level, 0, 3)
		var r: Vector2 = CROWD_LOD[q]
		for it in lod_nodes:
			var n := it[0] as MultiMeshInstance3D
			var lod: int = it[1]
			var frac: float = CROWD_FRONT_FRACTION[q] if it[2] == 0 else CROWD_FRACTION[q]
			n.multimesh.visible_instance_count = int(n.multimesh.instance_count * frac)
			# LOD0 [0, x] (front band only), LOD1 [x or 0, y], LOD2 [y, inf); 0 = that LOD is off
			var begin := 0.0
			var end := 0.0
			if lod == 0:
				end = r.x
				n.visible = r.x > 0.0
			elif lod == 1:
				begin = r.x if it[2] == 0 else 0.0
				end = r.y
				n.visible = r.y > 0.0
			else:
				begin = r.y
				n.visible = true
			n.visibility_range_begin = begin
			n.visibility_range_end = end
			n.visibility_range_begin_margin = 2.0 if begin > 0.0 else 0.0
			n.visibility_range_end_margin = 2.0 if end > 0.0 else 0.0
	var gfx := root.get_node_or_null("/root/Graphics")
	apply_quality.call(gfx.quality if gfx else 2)
	if gfx:
		gfx.quality_changed.connect(apply_quality)


static func _stand_rows() -> Array:
	var rows := []
	var w := 0.0
	var y := FRONT_WALL
	for r in LOWER_ROWS:
		w += ROW_DEPTH
		rows.append(Vector2(w - ROW_DEPTH * 0.5, y))
		y += LOWER_RISE
	w += CONCOURSE
	y += UPPER_WALL
	for r in UPPER_ROWS:
		w += ROW_DEPTH
		rows.append(Vector2(w - ROW_DEPTH * 0.5, y))
		y += UPPER_RISE
	return rows
