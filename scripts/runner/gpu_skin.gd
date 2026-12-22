class_name GpuSkin
extends RefCounted
## Skins a textured athlete in its own shaders (shaders/athlete_bones.gdshaderinc) instead of the
## engine's skinning pass. In a browser that pass ran once per surface and frame and cost as much as
## all the other athlete drawing together (WebGL2 transform feedback through ANGLE).
## Every frame, just before drawing, the 26 bone matrices go into one small float texture (one
## upload per athlete; Skeleton3D.skeleton_updated proved unreliable after a seek); the meshes are detached from the skeleton, so the engine stops skinning.
## Only for models imported with bone data in CUSTOM0 / CUSTOM1 (scripts/import/athlete_import.gd).

const AABB_MARGIN := 0.7                  ## m: the posed body stays inside the rest box grown by this

var texture: ImageTexture
var _skel: Skeleton3D
var _bones := PackedInt32Array()          # skin bind -> skeleton bone
var _binds: Array[Transform3D] = []
var _rel := Transform3D.IDENTITY          # skeleton space -> mesh space
var _data := PackedFloat32Array()
var _img: Image


## null if the model has no such meshes (then the engine keeps skinning it)
static func make(model: Node) -> GpuSkin:
	var meshes: Array[MeshInstance3D] = []
	for n in model.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh and mi.skin and mi.mesh.get_surface_count() > 0 \
				and mi.mesh.surface_get_format(0) & Mesh.ARRAY_FORMAT_CUSTOM1:
			meshes.append(mi)
	if meshes.is_empty():
		return null
	var skel := meshes[0].get_node_or_null(meshes[0].skeleton) as Skeleton3D
	if skel == null:
		return null
	var gs := GpuSkin.new()
	gs._skel = skel
	var skin := meshes[0].skin
	for i in skin.get_bind_count():
		var b := skin.get_bind_bone(i)
		gs._bones.append(b if b >= 0 else skel.find_bone(skin.get_bind_name(i)))
		gs._binds.append(skin.get_bind_pose(i))
	gs._rel = meshes[0].transform.affine_inverse()   # the meshes are children of the skeleton
	gs._data.resize(gs._bones.size() * 12)
	for i in gs._bones.size():                # identity until the first frame: reading the pose here
		gs._data[i * 12] = 1.0                # (before the animation has run) made a later seek of a
		gs._data[i * 12 + 5] = 1.0            # paused AnimationPlayer never reach the skeleton
		gs._data[i * 12 + 10] = 1.0
	gs._img = Image.create_from_data(gs._bones.size() * 3, 1, false, Image.FORMAT_RGBAF, gs._data.to_byte_array())
	gs.texture = ImageTexture.create_from_image(gs._img)
	for mi in meshes:
		mi.custom_aabb = mi.mesh.get_aabb().grow(AABB_MARGIN)
		mi.skin = null
		mi.skeleton = NodePath()
	RenderingServer.frame_pre_draw.connect(gs._upload)
	return gs


## hands the bone texture to one of the athlete's shader materials
func bind(mat: ShaderMaterial) -> void:
	mat.set_shader_parameter("bone_tex", texture)
	mat.set_shader_parameter("gpu_skin", true)


func _fill() -> void:
	var k := 0
	for i in _bones.size():
		var t := _rel * _skel.get_bone_global_pose(_bones[i]) * _binds[i]
		var b := t.basis
		_data[k] = b.x.x; _data[k + 1] = b.y.x; _data[k + 2] = b.z.x; _data[k + 3] = t.origin.x
		_data[k + 4] = b.x.y; _data[k + 5] = b.y.y; _data[k + 6] = b.z.y; _data[k + 7] = t.origin.y
		_data[k + 8] = b.x.z; _data[k + 9] = b.y.z; _data[k + 10] = b.z.z; _data[k + 11] = t.origin.z
		k += 12


func _upload() -> void:
	if not is_instance_valid(_skel):          # the athlete is gone
		RenderingServer.frame_pre_draw.disconnect(_upload)
		return
	if not _skel.is_visible_in_tree():
		return
	_fill()
	_img.set_data(_bones.size() * 3, 1, false, Image.FORMAT_RGBAF, _data.to_byte_array())
	texture.update(_img)
