class_name VisRange
extends RefCounted
## Visibility ranges for small, far objects (hurdles, flags, field props, balls...).
## Distances are given for the High preset and scaled by the graphics quality, so Low drops
## small props sooner and Ultra keeps them further. Beyond the range the object fades out
## (dithered) and is no longer drawn: fewer draw calls and no shimmering sub-pixel geometry.
##
## Guide (1080p, 70 deg FOV): a 1 m object is ~8 px tall at 100 m, ~4 px at 200 m.

const SCALE := [0.6, 0.8, 1.0, 1.4]          ## per quality level (Low .. Ultra)

## sizes of thing -> range in metres at High
const SMALL := 70.0          ## balls, cones, poles under ~0.5 m
const PROP := 100.0          ## field props, a single hurdle rack
const OBSTACLE := 140.0      ## race hurdles / launchers: visible across the infield (plan ahead)
const LARGE := 260.0         ## full-width gates and barriers


## apply `range_end` (at High) to every GeometryInstance3D in `node`; `follow` keeps it in step
## with later quality changes (leave it off for short-lived things like balls)
static func apply(node: Node, range_end: float, follow := true) -> void:
	if not is_instance_valid(node):
		return
	node.set_meta(&"vis_range", range_end)
	var ml := Engine.get_main_loop() as SceneTree
	var gfx: Node = ml.root.get_node_or_null(^"Graphics") if ml else null
	var level: int = gfx.quality if gfx else 2
	_set_range(node, range_end * SCALE[clampi(level, 0, 3)])
	if gfx and follow:
		node.add_to_group(&"vis_range")
		if not gfx.quality_changed.is_connected(_on_quality):
			gfx.quality_changed.connect(_on_quality)


## one listener for all of them: re-apply to everything in the group
static func _on_quality(level: int) -> void:
	var ml := Engine.get_main_loop() as SceneTree
	if ml == null:
		return
	for node in ml.get_nodes_in_group(&"vis_range"):
		_set_range(node, float(node.get_meta(&"vis_range")) * SCALE[clampi(level, 0, 3)])


static func _set_range(node: Node, end: float) -> void:
	var list := node.find_children("*", "GeometryInstance3D", true, false)
	if node is GeometryInstance3D:
		list.append(node)
	for gi in list:
		var g := gi as GeometryInstance3D
		g.visibility_range_end = end
		g.visibility_range_end_margin = end * 0.12
		g.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
