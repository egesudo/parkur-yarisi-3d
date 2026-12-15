class_name SurfaceLibrary
extends RefCounted
## Ground surface types. Each one is a real PhysicsMaterial (friction is used by the
## physics engine for every body), plus game data the runner reads when standing on it.
##
## The runner's traction is physically limited:  max horizontal accel = friction * g.
## Low friction (ice) therefore means slow acceleration, slow braking and sliding.

const SURFACES := {
	&"normal": {"friction": 1.0, "bounce": 0.0},
	&"ice": {"friction": 0.06, "bounce": 0.0},
	&"rubber": {"friction": 1.3, "bounce": 0.35},
	&"wood": {"friction": 0.7, "bounce": 0.05},
}

static var _materials: Dictionary = {}


static func get_material(surface: StringName) -> PhysicsMaterial:
	if not SURFACES.has(surface):
		surface = &"normal"
	if not _materials.has(surface):
		var data: Dictionary = SURFACES[surface]
		var m := PhysicsMaterial.new()
		m.resource_name = "Surface_%s" % surface
		m.friction = data.friction
		m.bounce = data.bounce
		_materials[surface] = m
	return _materials[surface]


static func names() -> PackedStringArray:
	var out := PackedStringArray()
	for k in SURFACES:
		out.append(String(k))
	return out
