class_name BallLauncher
extends Node3D
## Infield ball chute: when a runner comes within `trigger_ahead` metres of it, it rolls a
## medicine ball out across the lanes every `interval` seconds (randomised a little) while any
## runner is in range. Balls are real rigid
## bodies; they leave the track at the outer edge (or after max_age) and are removed.
## Local frame: +Z = launch direction (outward across the track), origin = chute exit.

signal ball_launched(ball: MedicineBall)

@export var interval := 1.6
## Most balls are rolled gently and die out in the inner lanes (rolling resistance takes
## ~0.9 m/s every second: 2.5 m/s stops ~3.5 m out, lane 2; 3.6 m/s ~7 m, lane 4); the rest
## cross the whole track. The inside line is the shortest, and the busiest.
@export var short_share := 0.7
@export var short_speed := Vector2(2.5, 3.6)     ## m/s range, across the lanes
@export var long_speed := Vector2(5.3, 6.3)
@export var trigger_ahead := 26.0                ## m before the launcher (along the track)
@export var trigger_behind := 3.0
@export var max_balls := 6

var track: StadiumTrack
var s_pos := 0.0                    ## track position of the launcher
var _cool := 0.5
var _rng := RandomNumberGenerator.new()
var _balls: Array[MedicineBall] = []


func _ready() -> void:
	_rng.seed = hash(name)
	add_child(AssetLibrary.instantiate("stadium/ball_launcher"))
	VisRange.apply(self, VisRange.OBSTACLE)


func _physics_process(delta: float) -> void:
	_balls = _balls.filter(func(b): return is_instance_valid(b))
	for b in _balls:
		if track and track.project(b.global_position).y > track.track_width() + 1.0:
			b.queue_free()
	_cool -= delta
	if _cool > 0.0 or track == null or _balls.size() >= max_balls:
		return
	var mgr := get_tree().get_first_node_in_group(&"race_manager") as RaceManager
	if mgr == null or mgr.state != RaceManager.RaceState.RACING:
		return
	var in_range := false
	for r in mgr.runners:
		var ds := s_pos - track.project(r.global_position).x
		if ds < trigger_ahead and ds > -trigger_behind:
			in_range = true
	if not in_range:
		return
	_cool = interval * _rng.randf_range(0.8, 1.25)
	_launch()


func _launch() -> void:
	var b := MedicineBall.new()
	b.name = "Ball"
	get_parent().add_child(b)
	b.global_position = global_transform * Vector3(_rng.randf_range(-0.15, 0.15), MedicineBall.RADIUS + 0.02, 0.2)
	var dir := global_basis.z
	var along := global_basis.x
	var sp := short_speed if _rng.randf() < short_share else long_speed
	b.linear_velocity = dir * _rng.randf_range(sp.x, sp.y) + along * _rng.randf_range(-0.6, 0.6)
	# already rolling (no skid phase): w = v / r around the axis perpendicular to the motion
	b.angular_velocity = Vector3.UP.cross(b.linear_velocity) / MedicineBall.RADIUS
	_balls.append(b)
	ball_launched.emit(b)


## relative chance (0..1) of meeting a ball at distance `d` from the inner kerb, from the launch
## mix above: every ball crosses lane 1, few reach the outer lanes
static func hazard(d: float) -> float:
	return clampf(1.0 - d / 6.0, 0.12, 1.0)
