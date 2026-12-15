class_name CrowdData
extends RefCounted
## Loads the baked spectator (tools/blender/crowd_vat.py): three LOD meshes and their vertex
## animation textures, and builds one ShaderMaterial per LOD. Cached: built once per run.
##   mesh: VERTEX = rest pose (bounds only), UV = face uv, UV2 = (vertex id, part), CUSTOM0 = crowd attrs
##   vat:  RGBA half, width = vertices, rows 0..F-1 positions, F..2F-1 normals

const DIR := "res://assets/crowd/"
const SHADER := preload("res://shaders/crowd.gdshader")

static var _cache := {}


## {meshes: [ArrayMesh x3], materials: [ShaderMaterial x3]} or {} if the data is missing
static func load_all() -> Dictionary:
	if not _cache.is_empty():
		return _cache
	var clips = JSON.parse_string(FileAccess.get_file_as_string(DIR + "crowd_clips.json"))
	if clips == null:
		return {}
	var starts := PackedFloat32Array()
	var lens := PackedFloat32Array()
	var loops := PackedFloat32Array()
	for name in clips.order:
		var c: Array = clips.clips[name]
		starts.append(c[0])
		lens.append(c[1])
		loops.append(1.0 if c[2] else 0.0)
	var frames: int = clips.frames
	var meshes := []
	var mats := []
	for lod in 3:
		var d = JSON.parse_string(FileAccess.get_file_as_string(DIR + "crowd_lod%d.json" % lod))
		var n: int = d.n
		var pos := PackedVector3Array()
		var uv := PackedVector2Array()
		var uv2 := PackedVector2Array()
		pos.resize(n)
		uv.resize(n)
		uv2.resize(n)
		var p: Array = d.pos
		var f: Array = d.fuv
		var part: Array = d.part
		for i in n:
			pos[i] = Vector3(p[3 * i], p[3 * i + 1], p[3 * i + 2])
			uv[i] = Vector2(f[2 * i], f[2 * i + 1])
			uv2[i] = Vector2(i, part[i])
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = pos
		arrays[Mesh.ARRAY_TEX_UV] = uv
		arrays[Mesh.ARRAY_TEX_UV2] = uv2
		arrays[Mesh.ARRAY_CUSTOM0] = PackedFloat32Array(d.crowd)
		arrays[Mesh.ARRAY_INDEX] = PackedInt32Array(d.tris)
		var m := ArrayMesh.new()
		m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {},
			Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
		meshes.append(m)
		var img := Image.create_from_data(n, 2 * frames, false, Image.FORMAT_RGBAH,
			FileAccess.get_file_as_bytes(DIR + "crowd_lod%d.vat" % lod))
		var mat := ShaderMaterial.new()
		mat.shader = SHADER
		mat.set_shader_parameter("vat", ImageTexture.create_from_image(img))
		mat.set_shader_parameter("vat_frames", frames)
		mat.set_shader_parameter("vat_fps", float(clips.fps))
		mat.set_shader_parameter("clip_start", starts)
		mat.set_shader_parameter("clip_len", lens)
		mat.set_shader_parameter("clip_loop", loops)
		mat.set_shader_parameter("lod_low", lod == 2)
		mat.set_shader_parameter("interp", lod == 0)
		mat.set_shader_parameter("face_detail", lod == 0)
		mats.append(mat)
	_cache = {"meshes": meshes, "materials": mats}
	return _cache
