@tool
class_name StaticProp
extends StaticBody3D
## Static level piece (floor, ramp, wall ...). Pick an asset id and a surface in the
## Inspector; the model and its collision are built automatically (also in the editor).

@export var asset_id: String = "":
	set(v):
		asset_id = v
		_queue_rebuild()
@export var collision_mode: PropBuilder.CollisionMode = PropBuilder.CollisionMode.TRIMESH:
	set(v):
		collision_mode = v
		_queue_rebuild()
@export_enum("normal", "ice", "rubber", "wood") var surface: String = "normal":
	set(v):
		surface = v
		_apply_surface()

var _rebuild_queued := false


func _ready() -> void:
	_apply_surface()
	_rebuild()


func _apply_surface() -> void:
	physics_material_override = SurfaceLibrary.get_material(StringName(surface))
	set_meta(&"surface", StringName(surface))


func _queue_rebuild() -> void:
	if not is_inside_tree() or _rebuild_queued:
		return
	_rebuild_queued = true
	_rebuild.call_deferred()


func _rebuild() -> void:
	_rebuild_queued = false
	PropBuilder.build(self, asset_id, collision_mode)
