class_name RaceTrigger
extends Area3D
## Box trigger across the track: a checkpoint (updates the runner's respawn point) or
## the finish line (emits runner_crossed).

signal runner_crossed(runner: RunnerBody)

@export var index := 0
@export var is_finish := false
@export var size := Vector3(16, 6, 2)
## lane x offsets used for respawn positions, relative to spawn_origin
@export var lanes := PackedFloat32Array([-4.5, -1.5, 1.5, 4.5])

var spawn_origin := Vector3.ZERO      ## global position on the track surface
var spawn_basis := Basis()            ## x = across the track (lane offsets), z = running direction


func _ready() -> void:
	collision_layer = Layers.TRIGGER
	collision_mask = Layers.RUNNER
	monitorable = false
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = size
	cs.shape = bs
	cs.position = Vector3(0, size.y * 0.5 - 1.0, 0)
	add_child(cs)
	body_entered.connect(_on_body_entered)


func respawn_transform_for(runner: RunnerBody) -> Transform3D:
	var x: float = lanes[runner.lane_index % lanes.size()]
	return Transform3D(Basis(), spawn_origin + spawn_basis.x * x + Vector3(0, 0.15, 0))


func _on_body_entered(body: Node) -> void:
	if not body is RunnerBody:
		return
	var r := body as RunnerBody
	if not is_finish and r.checkpoint_index < index:
		r.checkpoint_index = index
		r.respawn_transform = respawn_transform_for(r)
	runner_crossed.emit(r)
