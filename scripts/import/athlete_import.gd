@tool
extends EditorScenePostImport
## Import step of the textured athletes (assets/models/characters/runner_*.gltf): far fewer draw
## calls, same look. An athlete comes as seven surfaces (skin, eyes, brows, lashes, shoes, hair,
## kit); each one is skinned on its own and drawn in the depth pass, the colour pass and up to
## four shadow cascades, i.e. up to 49 draws for one runner, which a browser cannot afford.
##   * everything but skin and kit becomes one surface, "Bits_"; UV2.x says which part a vertex
##     belongs to (PART), shaders/athlete_tex_hair.gdshader draws them all
##   * shadows come from one simplified invisible body instead of every surface
##   * every vertex also carries its bones in CUSTOM0 (indices) and CUSTOM1 (weights), so the
##     athlete's shaders can skin it themselves (scripts/runner/gpu_skin.gd)
## The textures of the merged parts are kept in the material's "textures" metadata (AthleteLook).

const PART := {"HairTex_": 0, "HairShell_": 1, "ShoeTex_": 2, "Eye_": 3, "Lash_": 4, "BrowTex_": 5}
const SHADOW_DETAIL := 0.12               ## share of the triangles the shadow body keeps
const SKIN_FLAGS := (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT) \
		| (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT)


func _post_import(scene: Node) -> Object:
	var body: MeshInstance3D
	var kit: MeshInstance3D
	for n in scene.find_children("Athlete_*", "MeshInstance3D", true, false):
		if n.name.ends_with("_kit"):
			kit = n
		else:
			body = n
	if body == null or kit == null:
		push_error("athlete_import: no body / kit mesh in %s" % get_source_file())
		return scene
	var mesh := body.mesh as ArrayMesh
	var skin := -1
	var bits: Array = []                      # [arrays, part]
	var textures := {}
	var id := str(body.name).trim_prefix("Athlete_")
	for i in mesh.get_surface_count():
		var m := mesh.surface_get_material(i) as BaseMaterial3D
		if m.resource_name.begins_with("SkinTex_"):
			skin = i
			continue
		for prefix: String in PART:
			if m.resource_name.begins_with(prefix):
				bits.append([mesh.surface_get_arrays(i), PART[prefix]])
				if m.albedo_texture:
					textures[PART[prefix]] = m.albedo_texture
	if skin < 0 or bits.size() != mesh.get_surface_count() - 1:
		push_error("athlete_import: unexpected surfaces in %s" % get_source_file())
		return scene

	var shadow := _shadow_body([mesh.surface_get_arrays(skin), (kit.mesh as ArrayMesh).surface_get_arrays(0)], bits)
	var merged := _merge(bits)
	var mat := StandardMaterial3D.new()
	mat.resource_name = "Bits_" + id
	mat.set_meta(&"textures", textures)
	var surfaces := [[mesh.surface_get_arrays(skin), mesh.surface_get_material(skin)], [merged, mat]]
	mesh.shadow_mesh = null                   # it has the old surfaces
	mesh.clear_surfaces()
	for s in surfaces:
		_add_skinned(mesh, s[0], s[1])
	var kit_mesh := kit.mesh as ArrayMesh
	var kit_s := [kit_mesh.surface_get_arrays(0), kit_mesh.surface_get_material(0)]
	kit_mesh.shadow_mesh = null
	kit_mesh.clear_surfaces()
	_add_skinned(kit_mesh, kit_s[0], kit_s[1])

	var sh := MeshInstance3D.new()
	sh.name = "Athlete_%s_shadow" % id
	sh.mesh = shadow
	sh.skin = body.skin
	sh.transform = body.transform
	sh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	body.get_parent().add_child(sh)
	sh.owner = scene
	sh.skeleton = body.skeleton
	body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	kit.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return scene


## a surface with screen-size LODs and its bones also in CUSTOM0 / CUSTOM1
func _add_skinned(mesh: ArrayMesh, arrays: Array, mat: Material) -> void:
	var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
	var idx := PackedFloat32Array()
	idx.resize(bones.size())
	for i in bones.size():
		idx[i] = bones[i]
	arrays[Mesh.ARRAY_CUSTOM0] = idx
	arrays[Mesh.ARRAY_CUSTOM1] = PackedFloat32Array(arrays[Mesh.ARRAY_WEIGHTS])
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], _lods(arrays), SKIN_FLAGS)
	mesh.surface_set_material(mesh.get_surface_count() - 1, mat)


## one surface from several; UV2.x = part number. (Never add ARRAY_FLAG_COMPRESS_ATTRIBUTES to a
## skinned surface: the engine skins it wrongly.)
func _merge(parts: Array) -> Array:
	var v := PackedVector3Array()
	var nrm := PackedVector3Array()
	var uv := PackedVector2Array()
	var uv2 := PackedVector2Array()
	var col := PackedColorArray()
	var bones := PackedInt32Array()
	var weights := PackedFloat32Array()
	var idx := PackedInt32Array()
	for p in parts:
		var a: Array = p[0]
		var first := v.size()
		var n: int = a[Mesh.ARRAY_VERTEX].size()
		v.append_array(a[Mesh.ARRAY_VERTEX])
		nrm.append_array(a[Mesh.ARRAY_NORMAL])
		uv.append_array(a[Mesh.ARRAY_TEX_UV])
		var c = a[Mesh.ARRAY_COLOR]
		for i in n:
			uv2.append(Vector2(p[1], 0.0))
			col.append(c[i] if c != null else Color.BLACK)
		bones.append_array(a[Mesh.ARRAY_BONES])
		weights.append_array(a[Mesh.ARRAY_WEIGHTS])
		for i: int in a[Mesh.ARRAY_INDEX]:
			idx.append(first + i)
	var out := []
	out.resize(Mesh.ARRAY_MAX)
	out[Mesh.ARRAY_VERTEX] = v
	out[Mesh.ARRAY_NORMAL] = nrm
	out[Mesh.ARRAY_TEX_UV] = uv
	out[Mesh.ARRAY_TEX_UV2] = uv2
	out[Mesh.ARRAY_COLOR] = col
	out[Mesh.ARRAY_BONES] = bones
	out[Mesh.ARRAY_WEIGHTS] = weights
	out[Mesh.ARRAY_INDEX] = idx
	return out


## screen-size LODs like the importer's own: {edge length: indices}
func _lods(arrays: Array) -> Dictionary:
	var im := ImporterMesh.new()
	var a := arrays.duplicate()
	a[Mesh.ARRAY_CUSTOM0] = null           # the LODs only need the geometry
	a[Mesh.ARRAY_CUSTOM1] = null
	im.add_surface(Mesh.PRIMITIVE_TRIANGLES, a)
	im.generate_lods(60.0, 25.0, [])
	var out := {}
	for l in im.get_surface_lod_count(0):
		out[im.get_surface_lod_size(0, l)] = im.get_surface_lod_indices(0, l)
	return out


## skin, kit, shoes and hair in one simplified surface: positions, normals and bones only
func _shadow_body(big: Array, bits: Array) -> ArrayMesh:
	var v := PackedVector3Array()
	var nrm := PackedVector3Array()
	var bones := PackedInt32Array()
	var weights := PackedFloat32Array()
	var idx := PackedInt32Array()
	var parts: Array = []
	for a in big:
		parts.append([a, -1])
	for p in bits:
		if p[1] in [PART["ShoeTex_"], PART["HairShell_"], PART["HairTex_"]]:
			parts.append(p)                   # eyes, lashes and brows cast no visible shadow
	for p in parts:
		var a: Array = p[0]
		var tris: PackedInt32Array = a[Mesh.ARRAY_INDEX]
		if p[1] == PART["HairShell_"]:        # the innermost shell is the hair's silhouette
			var inner := PackedInt32Array()
			for t in range(0, tris.size(), 3):
				if a[Mesh.ARRAY_COLOR][tris[t]].g < 0.4:
					inner.append_array(tris.slice(t, t + 3))
			tris = inner
		else:
			var want := tris.size() * SHADOW_DETAIL
			var lods := _lods(a)
			for e: float in lods:             # the coarsest level that keeps enough
				if lods[e].size() >= want and lods[e].size() < tris.size():
					tris = lods[e]
		var per: int = a[Mesh.ARRAY_BONES].size() / a[Mesh.ARRAY_VERTEX].size()
		var moved := {}                       # old vertex -> new one, only those still used
		for i in tris:
			if not moved.has(i):
				moved[i] = v.size()
				v.append(a[Mesh.ARRAY_VERTEX][i])
				nrm.append(a[Mesh.ARRAY_NORMAL][i])
				for k in per:
					bones.append(a[Mesh.ARRAY_BONES][i * per + k])
					weights.append(a[Mesh.ARRAY_WEIGHTS][i * per + k])
			idx.append(moved[i])
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = v
	arr[Mesh.ARRAY_NORMAL] = nrm
	arr[Mesh.ARRAY_BONES] = bones
	arr[Mesh.ARRAY_WEIGHTS] = weights
	arr[Mesh.ARRAY_INDEX] = idx
	var out := ArrayMesh.new()
	var m := StandardMaterial3D.new()
	m.resource_name = "Shadow"
	m.emission_enabled = true                 # black: no extra shader for the browser (StadiumBuilder._std)
	m.emission = Color.BLACK
	_add_skinned(out, arr, m)
	print("athlete_import: %s shadow body %d triangles" % [get_source_file().get_file(), idx.size() / 3])
	return out
