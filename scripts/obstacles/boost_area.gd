@tool
class_name BoostArea
extends Area3D
## Speed pad / booster ramp trigger: gives runners an instant push along the area's +Z.

@export var asset_id := ""                    ## optional visual (e.g. environment/speed_pad)
@export var size := Vector3(4, 1.2, 4)
@export var forward_speed := 8.0              ## m/s added along +Z
@export var up_speed := 0.0                   ## m/s added upward
@export var bonus_duration := 1.6

var _cooldown := {}


func _ready() -> void:
	collision_layer = Layers.TRIGGER
	collision_mask = Layers.RUNNER
	monitorable = false
	if not asset_id.is_empty():   # visual only: a flat pad must not be a step to trip over
		var holder := StaticBody3D.new()   # visual + thin solid pad
		holder.set_meta(PropBuilder.GENERATED_META, true)
		add_child(holder)
		PropBuilder.build(holder, asset_id, PropBuilder.CollisionMode.NONE)
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = size
	cs.shape = bs
	cs.position = Vector3(0, size.y * 0.5, 0)
	add_child(cs)
	if not Engine.is_editor_hint():
		body_entered.connect(_on_body_entered)


func _on_body_entered(body: Node) -> void:
	if body is RunnerBody:
		var now := Time.get_ticks_msec()
		if now - int(_cooldown.get(body.get_instance_id(), -100000)) < 600:
			return
		_cooldown[body.get_instance_id()] = now
		body.boost(global_basis.z, forward_speed, up_speed, bonus_duration)
