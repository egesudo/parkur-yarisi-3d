class_name PropBuilder
extends RefCounted
## Builds the visual model + matching collision shapes for a physics body from an
## asset id. Collision is generated from the model's own meshes, so swapping in a
## different .glb automatically gives matching collision.

enum CollisionMode { TRIMESH, CONVEX, BOX, NONE }   ## NONE = visual only (caller adds shapes)

const GENERATED_META := &"_prop_generated"


static func build(body: CollisionObject3D, asset_id: String, mode: CollisionMode) -> Node3D:
	clear(body)
	if asset_id.is_empty():
		return null
	var model := AssetLibrary.instantiate(asset_id)
	model.set_meta(GENERATED_META, true)
	body.add_child(model)  # no owner -> never saved into the .tscn
	var meshes: Array[MeshInstance3D] = []
	_collect_meshes(model, meshes)
	if meshes.is_empty() or mode == CollisionMode.NONE:
		return model
	if mode == CollisionMode.BOX:
		var aabb := AABB()
		var first := true
		for mi in meshes:
			var xf := _relative_transform(body, mi)
			var box_aabb: AABB = xf * mi.get_aabb()
			aabb = box_aabb if first else aabb.merge(box_aabb)
			first = false
		var shape := BoxShape3D.new()
		shape.size = aabb.size
		_add_shape(body, shape, Transform3D(Basis(), aabb.get_center()))
	else:
		for mi in meshes:
			if mi.mesh == null:
				continue
			var shape: Shape3D
			if mode == CollisionMode.TRIMESH:
				shape = mi.mesh.create_trimesh_shape()
			else:
				shape = mi.mesh.create_convex_shape(true, true)
			if shape:
				_add_shape(body, shape, _relative_transform(body, mi))
	return model


static func clear(body: Node) -> void:
	for c in body.get_children():
		if c.has_meta(GENERATED_META):
			body.remove_child(c)
			c.queue_free()


static func _add_shape(body: Node, shape: Shape3D, xf: Transform3D) -> void:
	var cs := CollisionShape3D.new()
	cs.shape = shape
	cs.transform = xf
	cs.set_meta(GENERATED_META, true)
	body.add_child(cs)


static func _collect_meshes(n: Node, out: Array[MeshInstance3D]) -> void:
	if n is MeshInstance3D:
		out.append(n)
	for c in n.get_children():
		_collect_meshes(c, out)


## Transform of `node` expressed in `root`'s local space (works before entering the tree).
static func _relative_transform(root: Node3D, node: Node3D) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var n: Node = node
	while n != null and n != root:
		if n is Node3D:
			xf = (n as Node3D).transform * xf
		n = n.get_parent()
	return xf
