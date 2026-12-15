@tool
class_name StadiumTrack
extends RaceCourse
## Standard 400 m athletics oval inside a stadium (visible in the editor too).
##
## Track coordinates
##   s = metres along the measurement line (0.30 m outside the inner kerb, as in the rules),
##       from the finish line in the running direction (anticlockwise seen from above)
##   d = metres outward from the inner kerb; lane k (1..8) spans d in [(k-1)*w, k*w]
## Layout: home straight on the +Z side (running +X there), finish line at its end (x = +L/2),
## bend 1 around (+L/2, 0), back straight on the -Z side, bend 2 around (-L/2, 0).
## On the bends an inner lane is genuinely shorter: lane choice matters.

@export var rebuild_now := false:
	set(v):
		if v:
			build()
@export var straight := 84.39               ## m, each straight
@export var kerb_radius := 36.5             ## m, inner kerb radius of the bends
@export var lane_width := 1.22
@export var lane_count := 8
@export var start_lanes := PackedInt32Array([1, 2, 3, 4, 5, 6, 7, 8])   ## lane number of each start slot
@export var start_s := 1.6                  ## start a little past the line (the finish is at s = 400)
@export var build_visuals := true
@export var crowd_in_editor := false
@export var with_obstacles := true
## 400 m hurdles: staggered start so every lane runs the same distance, each runner stays in
## their own lane, ten 0.914 m hurdles per lane (set from Settings.race_mode at start-up)
@export var staggered := false
@export var sun_direction := Vector3(0.92, -0.30, 0.22)    ## low sun over the west stand: runners on the back straight run into it

const MEAS := 0.30                          ## measurement line offset from the kerb
const APRON := 1.6                          ## red run-off outside the last lane
const AD_GAP := 0.4                         ## apron -> LED ribbon
const STAND_GAP := 1.4                      ## LED ribbon -> front wall of the stands

var _rng := RandomNumberGenerator.new()
var obstacles: TrackObstacles


func _ready() -> void:
	if not Engine.is_editor_hint():
		var st := get_node_or_null(^"/root/Settings")
		if st:
			staggered = st.race_mode == &"400h"
	build()
	if not Engine.is_editor_hint():
		for light in get_tree().get_nodes_in_group(&"sun"):
			if light is DirectionalLight3D:
				(light as DirectionalLight3D).global_basis = Basis.looking_at(sun_direction.normalized(), Vector3.UP)


# =================================================================== track maths

func track_width() -> float:
	return lane_width * lane_count


func ad_d() -> float:
	return track_width() + APRON + AD_GAP


func stand_d() -> float:
	return ad_d() + STAND_GAP


func bend_length() -> float:
	return PI * (kerb_radius + MEAS)


func total() -> float:
	return 2.0 * straight + 2.0 * bend_length()


func lane_centre(lane: int) -> float:
	return (lane - 0.5) * lane_width


## world position of track coordinate (s, d), on the ground
func point(s: float, d: float) -> Vector3:
	s = fposmod(s, total())
	var c := bend_length()
	var rm := kerb_radius + MEAS
	var r := kerb_radius + d
	var hl := straight * 0.5
	if s < c:
		var phi := s / rm
		return Vector3(hl + r * sin(phi), 0.0, r * cos(phi))
	s -= c
	if s < straight:
		return Vector3(hl - s, 0.0, -r)
	s -= straight
	if s < c:
		var phi := s / rm
		return Vector3(-hl - r * sin(phi), 0.0, -r * cos(phi))
	s -= c
	return Vector3(-hl + s, 0.0, r)


## unit vector pointing away from the infield at s
func outward(s: float) -> Vector3:
	s = fposmod(s, total())
	var c := bend_length()
	var rm := kerb_radius + MEAS
	if s < c:
		var phi := s / rm
		return Vector3(sin(phi), 0.0, cos(phi))
	s -= c
	if s < straight:
		return Vector3(0, 0, -1)
	s -= straight
	if s < c:
		var phi := s / rm
		return Vector3(-sin(phi), 0.0, -cos(phi))
	return Vector3(0, 0, 1)


## running direction at s
func tangent(s: float) -> Vector3:
	return Vector3.UP.cross(outward(s))


## x = runner's left (toward the infield), y = up, z = running direction
func frame(s: float, d: float) -> Transform3D:
	var t := tangent(s)
	return Transform3D(Basis(-outward(s), Vector3.UP, t), point(s, d))


## (s, d) of a world position
func project(p: Vector3) -> Vector2:
	var hl := straight * 0.5
	var rm := kerb_radius + MEAS
	var c := bend_length()
	if p.x > hl:
		var rel := Vector2(p.x - hl, p.z)
		return Vector2(atan2(rel.x, rel.y) * rm, rel.length() - kerb_radius)
	if p.x < -hl:
		var rel := Vector2(p.x + hl, p.z)
		return Vector2(c + straight + atan2(-rel.x, -rel.y) * rm, rel.length() - kerb_radius)
	if p.z < 0.0:
		return Vector2(c + (hl - p.x), -p.z - kerb_radius)
	return Vector2(2.0 * c + straight + (p.x + hl), p.z - kerb_radius)


func direction_at(pos: Vector3) -> Vector3:
	return tangent(project(pos).x)


## radius of a lane's measurement line on the bends (lane 1: 0.30 m from the kerb, others 0.20 m
## from their inner line, as in the rules)
func meas_radius(lane: int) -> float:
	return kerb_radius + (MEAS if lane <= 1 else (lane - 1) * lane_width + 0.20)


## real metres run in `lane` from s = 0 to s (the bends are longer in the outer lanes)
func lane_metres(s: float, lane: int) -> float:
	var k := meas_radius(lane) / (kerb_radius + MEAS)
	var c := bend_length()
	var left := clampf(s, 0.0, total())
	var out := 0.0
	for seg in [[c, k], [straight, 1.0], [c, k], [straight, 1.0]]:
		var take := minf(left, seg[0])
		out += take * seg[1]
		left -= take
	return out


## inverse of lane_metres: the s at which `lane` has covered m metres from s = 0
func lane_s(m: float, lane: int) -> float:
	var k := meas_radius(lane) / (kerb_radius + MEAS)
	var c := bend_length()
	var acc := 0.0
	for seg in [[c, k], [straight, 1.0], [c, k], [straight, 1.0]]:
		var real: float = seg[0] * seg[1]
		if m <= real:
			return acc + m / seg[1]
		m -= real
		acc += seg[0]
	return total()


## metres still to run in `lane` from s to the finish
func remaining_metres(s: float, lane: int) -> float:
	return lane_metres(total(), lane) - lane_metres(s, lane)


## staggered start line of a lane: the same distance to the finish as lane 1 from start_s
func lane_start_s(lane: int) -> float:
	if not staggered:
		return start_s
	return lane_s(lane_metres(total(), lane) - (total() - start_s), lane)


## switch between the standard layout and 400 m hurdles without rebuilding the stadium
## (only before the runners are placed)
func set_staggered(on: bool) -> void:
	staggered = on
	_layout()


func lane_of(pos: Vector3) -> int:
	return clampi(int(floor(project(pos).y / lane_width)) + 1, 1, lane_count)


func lane_count_total() -> int:
	return lane_count


func map_outline() -> PackedVector3Array:
	var out := PackedVector3Array()
	var s := 0.0
	while s < total():
		out.append(point(s, track_width() * 0.5))
		s += 5.0
	return out


## swoop from high above the far bend down to the start line, then into the chase camera
func intro_shots() -> Array:
	var hl := straight * 0.5
	var mid := track_width() * 0.5
	var start := point(start_s, mid)
	var ahead := frame(start_s + 16.0, mid)
	return [
		[Vector3(-hl - 70.0, 48.0, -30.0), Vector3(hl * 0.3, 0.0, 6.0)],
		[Vector3(hl + 6.0, 22.0, kerb_radius + 46.0), start + Vector3(0, 1.0, 0)],
		[ahead.origin + ahead.basis.x * 2.0 + Vector3(0, 2.4, 0), start + Vector3(0, 1.1, 0)],
	]


func progress_of(pos: Vector3) -> float:
	if staggered:
		# in their own lane: by the metres that lane still has to run (the stagger evens it out)
		return clampf(1.0 - remaining_metres(project(pos).x, lane_of(pos)) / total(), 0.0, 1.0)
	return clampf(project(pos).x / total(), 0.0, 1.0)


func length() -> float:
	return total()


# =================================================================== build

func build() -> void:
	for c in get_children():
		remove_child(c)
		c.queue_free()
	start_transforms.clear()
	checkpoints.clear()
	waypoints.clear()
	podium_spots.clear()
	finish_trigger = null
	requires_all_checkpoints = true
	lane_mode = true
	_rng.seed = 11

	var mid := track_width() * 0.5
	lane_offsets = PackedFloat32Array()
	for i in start_lanes.size():
		lane_offsets.append(mid - lane_centre(start_lanes[i]))    # + = runner's left = toward the infield
	_starts()

	_ground()
	if not Engine.is_editor_hint():
		# checkpoints every 50 m (respawn points; all of them are needed to finish the lap)
		var n := int(total() / 50.0) - 1
		for i in n:
			_checkpoint(i, 50.0 * (i + 1))
		finish_trigger = RaceTrigger.new()
		finish_trigger.name = "FinishLine"
		finish_trigger.is_finish = true
		finish_trigger.size = Vector3(track_width() + 2.0 * APRON, 8, 0.8)
		var ff := frame(total() - 0.45, mid)
		finish_trigger.transform = ff
		add_child(finish_trigger)
	# AI path: the middle of the track every 4 m, a bit past the finish
	var s := 4.0
	while s < total() + 24.0:
		waypoints.append({"pos": point(s, mid), "width": track_width(), "tag": "track"})
		s += 4.0

	# podium on the infield, facing the home straight
	podium_transform = Transform3D(Basis(), Vector3(0, 0, kerb_radius - 12.0))
	_prop("environment/podium", podium_transform, PropBuilder.CollisionMode.TRIMESH)
	for spot in [Vector3(0, 1.5, 0), Vector3(-2.3, 1.0, 0), Vector3(2.3, 0.7, 0)]:
		podium_spots.append(podium_transform * spot)
	for i in 3:
		var lbl := Label3D.new()
		lbl.text = str(i + 1)
		lbl.font_size = 96
		lbl.pixel_size = 0.01
		lbl.modulate = Color(0.1, 0.1, 0.12)
		lbl.outline_size = 0
		lbl.position = podium_transform * Vector3([0.0, -2.3, 2.3][i], [1.5, 1.0, 0.7][i] * 0.5, 1.12)
		add_child(lbl)

	if build_visuals:
		StadiumBuilder.build(self, crowd_in_editor or not Engine.is_editor_hint())
	obstacles = null
	_obstacles()
	built.emit()


func _starts() -> void:
	start_transforms.clear()
	fixed_lanes = staggered
	for i in start_lanes.size():
		var f := frame(lane_start_s(start_lanes[i]), lane_centre(start_lanes[i]))
		start_transforms.append(Transform3D(f.basis, f.origin + Vector3(0, 0.1, 0)))


func _obstacles() -> void:
	if obstacles:
		remove_child(obstacles)
		obstacles.queue_free()
		obstacles = null
	if with_obstacles and not Engine.is_editor_hint():
		obstacles = TrackObstacles.new()
		obstacles.name = "Obstacles"
		add_child(obstacles)
		obstacles.build(self)


## start lines and obstacles for the current mode
func _layout() -> void:
	_starts()
	_obstacles()
	built.emit()


func _ground() -> void:
	var body := StaticBody3D.new()
	body.name = "Ground"
	body.collision_layer = Layers.WORLD
	body.collision_mask = 0
	body.physics_material_override = SurfaceLibrary.get_material(&"normal")
	body.set_meta(&"surface", &"normal")
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(700, 2, 600)
	cs.shape = box
	cs.position = Vector3(0, -1, 0)
	body.add_child(cs)
	add_child(body)


func _checkpoint(i: int, s: float) -> void:
	var t := RaceTrigger.new()
	t.name = "Checkpoint%d" % i
	t.index = i
	t.size = Vector3(track_width() + 2.0 * APRON, 8, 2)
	var f := frame(s, track_width() * 0.5)
	t.transform = f
	t.spawn_origin = f.origin
	t.spawn_basis = f.basis
	t.lanes = lane_offsets
	add_child(t)
	checkpoints.append(t)


func _prop(asset: String, xf: Transform3D, mode: PropBuilder.CollisionMode) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = Layers.WORLD
	body.collision_mask = 0
	body.transform = xf
	add_child(body)
	PropBuilder.build(body, asset, mode)
	return body


## decoration without collision
func decor(asset: String, xf: Transform3D) -> Node3D:
	var m := AssetLibrary.instantiate(asset)
	m.transform = xf * m.transform
	add_child(m)
	return m
