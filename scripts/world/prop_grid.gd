@tool
class_name PropGrid
extends Node3D
## Lays out a grid of StaticProps (e.g. floor tiles). Children are generated, not saved.

@export var asset_id := "environment/ground_tile":
	set(v):
		asset_id = v
		_queue()
@export var count_x := 3:
	set(v):
		count_x = maxi(v, 1)
		_queue()
@export var count_z := 8:
	set(v):
		count_z = maxi(v, 1)
		_queue()
@export var spacing := Vector2(10, 10):
	set(v):
		spacing = v
		_queue()
@export_enum("normal", "ice", "rubber", "wood") var surface := "normal":
	set(v):
		surface = v
		_queue()

var _queued := false


func _ready() -> void:
	_build()


func _queue() -> void:
	if is_inside_tree() and not _queued:
		_queued = true
		_build.call_deferred()


func _build() -> void:
	_queued = false
	for c in get_children():
		if c.has_meta(PropBuilder.GENERATED_META):
			remove_child(c)
			c.queue_free()
	for ix in count_x:
		for iz in count_z:
			var p := StaticProp.new()
			p.set_meta(PropBuilder.GENERATED_META, true)
			p.position = Vector3((ix - (count_x - 1) * 0.5) * spacing.x, 0, iz * spacing.y)
			p.surface = surface
			p.collision_mode = PropBuilder.CollisionMode.BOX
			p.asset_id = asset_id
			add_child(p)
