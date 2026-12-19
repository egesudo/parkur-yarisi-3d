class_name HurdleBatch
extends Node3D
## Draws many hurdles with a few MultiMeshes instead of one model (three materials = three draw
## calls, more in the shadow passes) per hurdle: 80 hurdles of the 400 m race were the largest
## block of draw calls, and each one is expensive in a browser (WebGL -> ANGLE -> Direct3D).
##
## Every TrackHurdle stays a rigid body of its own; while one is awake (knocked over, sliding)
## its instance follows the body every frame, at rest nothing is updated.

const PER_CHUNK := 8                  ## neighbours along the track share a MultiMesh: culling and
                                      ## the visibility range still work along the oval
const ROOM := 4.0                     ## m around a chunk a knocked-over hurdle may slide

var _hurdles: Array[TrackHurdle] = []
var _where: Array = []                # per hurdle: [its chunk's MultiMeshInstance3Ds, index in them]
var _live := PackedByteArray()        # 1 = the instance still has to follow the body


## Takes over the drawing of `hurdles` (in track order; created with `batched` = true).
func setup(hurdles: Array[TrackHurdle]) -> void:
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF   # set every frame in _process
	_hurdles = hurdles
	_live.resize(hurdles.size())
	_live.fill(1)
	for first in range(0, hurdles.size(), PER_CHUNK):
		var xfs: Array[Transform3D] = []
		for i in range(first, mini(first + PER_CHUNK, hurdles.size())):
			xfs.append(_drawn(hurdles[i], hurdles[i].transform))
		var nodes := make(xfs, VisRange.OBSTACLE)
		for n in nodes:
			add_child(n)
		for k in xfs.size():
			_where.append([nodes, k])


## MultiMeshes showing the hurdle model at each of `xfs`.
static func make(xfs: Array[Transform3D], vis_range: float) -> Array[MultiMeshInstance3D]:
	var out: Array[MultiMeshInstance3D] = []
	var model := AssetLibrary.instantiate("stadium/hurdle")
	for n in model.find_children("*", "MeshInstance3D", true, false):
		var src := n as MeshInstance3D
		if src.mesh == null:
			continue
		var local := Transform3D.IDENTITY          # the mesh inside the model
		var p: Node = src
		while p is Node3D:
			local = (p as Node3D).transform * local
			p = p.get_parent()
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = _light_mesh(src)
		mm.instance_count = xfs.size()
		var box := AABB()
		for i in xfs.size():
			mm.set_instance_transform(i, xfs[i] * local)
			var b := xfs[i] * local * src.mesh.get_aabb()
			box = b if i == 0 else box.merge(b)
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "Hurdles"
		mmi.multimesh = mm
		mmi.custom_aabb = box.grow(ROOM)
		mmi.set_meta(&"local", local)
		VisRange.apply(mmi, vis_range)
		out.append(mmi)
	model.free()
	return out


## the model's mesh with materials that use the shader the stadium's other MultiMeshes already
## have (black emission, see StadiumBuilder._std): no extra compile in the browser
static func _light_mesh(src: MeshInstance3D) -> Mesh:
	var mesh := src.mesh.duplicate() as Mesh
	for s in mesh.get_surface_count():
		var m := src.get_active_material(s)
		if m is BaseMaterial3D:
			var b := m.duplicate() as BaseMaterial3D
			b.emission_enabled = true
			b.emission = Color.BLACK
			if b.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED:
				b.cull_mode = BaseMaterial3D.CULL_BACK
			m = b
		mesh.surface_set_material(s, m)
	return mesh


static func _drawn(h: TrackHurdle, xf: Transform3D) -> Transform3D:
	return xf * Transform3D(Basis.from_scale(Vector3(1.0, h.height / TrackHurdle.BAR_HEIGHT, 1.0)), Vector3.ZERO)


func _process(_delta: float) -> void:
	for i in _hurdles.size():
		var h := _hurdles[i]
		var awake := not h.sleeping
		if not awake and _live[i] == 0:
			continue
		_live[i] = 1 if awake else 0             # one last update after it came to rest
		var xf := _drawn(h, h.get_global_transform_interpolated() if awake else h.global_transform)
		xf = global_transform.affine_inverse() * xf
		for n: MultiMeshInstance3D in _where[i][0]:
			n.multimesh.set_instance_transform(_where[i][1], xf * (n.get_meta(&"local") as Transform3D))
