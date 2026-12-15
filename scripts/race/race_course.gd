@tool
class_name RaceCourse
extends Node3D
## What a race needs from a course, whatever its shape (the straight sky course, the stadium oval).
## RaceManager, AIController and the HUD only talk to this interface.

signal built

var start_transforms: Array[Transform3D] = []   ## per start slot; basis.z = initial facing
var checkpoints: Array[RaceTrigger] = []
var finish_trigger: RaceTrigger
## AI path: [{pos: Vector3, width: float, tag: String, node: Node3D (optional, moving target)}]
var waypoints: Array[Dictionary] = []
## AI lateral offset per start slot, metres to the runner's LEFT of the waypoint line
var lane_offsets := PackedFloat32Array()
var podium_transform := Transform3D.IDENTITY     ## podium origin (bottom centre), front = local +Z
var podium_spots: Array[Vector3] = []            ## 1st, 2nd, 3rd standing positions (global)
## true for laps: the finish only counts after the runner has passed every checkpoint
var requires_all_checkpoints := false


## 0 at the start line, 1 at the finish line.
func progress_of(_pos: Vector3) -> float:
	return 0.0


## race distance in metres
func length() -> float:
	return 1.0


## Lane racing (stadium): the player switches lanes instead of steering freely.
var lane_mode := false

## Every runner keeps their own lane for the whole race (400 m: staggered start, no lane changes).
var fixed_lanes := false


## running direction of the course at a position (flat, unit), ZERO if the course has none
func direction_at(_pos: Vector3) -> Vector3:
	return Vector3.ZERO


## lane number (1..n) at a position, 0 if the course has no lanes
func lane_of(_pos: Vector3) -> int:
	return 0


func lane_count_total() -> int:
	return 0


## closed outline for the HUD mini map (world points, y ignored); empty = no map
func map_outline() -> PackedVector3Array:
	return PackedVector3Array()


## Countdown flyover: [[eye, look_at], ...] in world space; empty = no flyover
func intro_shots() -> Array:
	return []
