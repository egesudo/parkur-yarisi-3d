@tool
class_name DynamicProp
extends RigidBody3D
## Free physics object (crate, barrel ...) that runners can push and get hit by.
## Collision is always convex (required for moving rigid bodies).

@export var asset_id: String = "":
	set(v):
		asset_id = v
		if is_inside_tree():
			_rebuild.call_deferred()
@export var use_box_collision := true
@export_enum("normal", "ice", "rubber", "wood") var surface: String = "wood":
	set(v):
		surface = v
		physics_material_override = SurfaceLibrary.get_material(StringName(surface))


func _ready() -> void:
	physics_material_override = SurfaceLibrary.get_material(StringName(surface))
	collision_layer = Layers.OBSTACLE
	collision_mask = Layers.OBSTACLE_MASK
	set_meta(&"surface", StringName(surface))
	_rebuild()


func _rebuild() -> void:
	var mode := PropBuilder.CollisionMode.BOX if use_box_collision else PropBuilder.CollisionMode.CONVEX
	PropBuilder.build(self, asset_id, mode)
