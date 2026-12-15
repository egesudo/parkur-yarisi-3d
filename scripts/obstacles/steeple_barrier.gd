class_name SteepleBarrier
extends StaticBody3D
## Fixed steeplechase barrier (0.914 m, 12.7 cm beam) across all lanes. It does not move:
## running into it is a hard collision (RunnerBody detects the velocity change and stumbles).
## The beam top is walkable, so a runner can step on it, the classic water-jump technique.
## Local frame: +Z = running direction, origin = ground under the beam's centre.

const HEIGHT := 0.914
const BEAM := 0.127
var width := 9.96


func _init() -> void:
	collision_layer = Layers.WORLD
	collision_mask = 0
	physics_material_override = SurfaceLibrary.get_material(&"wood")
	set_meta(&"surface", &"wood")
	set_meta(&"ai_action", &"jump")
	set_meta(&"obstacle", &"barrier")


func _ready() -> void:
	var cs := CollisionShape3D.new()
	var b := BoxShape3D.new()
	b.size = Vector3(width, BEAM, BEAM)
	cs.shape = b
	cs.position = Vector3(0, HEIGHT - BEAM * 0.5, 0)
	add_child(cs)
	# trestles on every second lane line
	for k in 5:
		var p := CollisionShape3D.new()
		var pb := BoxShape3D.new()
		pb.size = Vector3(0.09, HEIGHT - BEAM, 0.09)
		p.shape = pb
		p.position = Vector3(-2.0 * 2.44 + k * 2.44, (HEIGHT - BEAM) * 0.5, 0)
		add_child(p)
	add_child(AssetLibrary.instantiate("stadium/steeple_barrier"))
