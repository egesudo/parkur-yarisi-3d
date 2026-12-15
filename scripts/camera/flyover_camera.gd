class_name FlyoverCamera
extends Camera3D
## Pre-race flyover: glides through the course's intro shots ([eye, look_at] pairs) along a
## Catmull-Rom path and lands exactly on the chase camera, then hands over to it.

signal finished

var _keys: Array = []          # [[eye, look], ...] (the last one is filled from the chase camera)
var _end_cam: Camera3D
var _t := 0.0
var _duration := 1.0
var _playing := false


func play(shots: Array, end_camera: Camera3D, duration: float) -> void:
	_keys = shots.duplicate()
	_end_cam = end_camera
	_duration = maxf(duration, 0.1)
	_t = 0.0
	_playing = true
	fov = 62.0
	far = 2000.0
	_keys.append(_chase_key())
	_apply(0.0)
	make_current()


func skip() -> void:
	if _playing:
		_t = _duration


func is_playing() -> bool:
	return _playing


func _chase_key() -> Array:
	if _end_cam == null:
		return _keys[-1]
	var eye := _end_cam.global_position
	return [eye, eye - _end_cam.global_basis.z * 12.0]


func _process(delta: float) -> void:
	if not _playing:
		return
	_t += delta
	_keys[-1] = _chase_key()                     # the chase camera may still be settling
	var u := clampf(_t / _duration, 0.0, 1.0)
	_apply(u)
	if u >= 1.0:
		_playing = false
		if _end_cam:
			_end_cam.make_current()
		finished.emit()


func _apply(u: float) -> void:
	var e := u * u * (3.0 - 2.0 * u)               # ease in-out
	var segs := _keys.size() - 1
	var x := e * segs
	var i := mini(int(x), segs - 1)
	var f := x - i
	var eye := _cr(_pt(i - 1, 0), _pt(i, 0), _pt(i + 1, 0), _pt(i + 2, 0), f)
	var look := _cr(_pt(i - 1, 1), _pt(i, 1), _pt(i + 1, 1), _pt(i + 2, 1), f)
	if eye.distance_to(look) > 0.01:
		look_at_from_position(eye, look)
	if _end_cam:
		fov = lerpf(62.0, _end_cam.fov, smoothstep(0.7, 1.0, u))


func _pt(i: int, which: int) -> Vector3:
	return _keys[clampi(i, 0, _keys.size() - 1)][which]


static func _cr(p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, t: float) -> Vector3:
	var t2 := t * t
	var t3 := t2 * t
	return 0.5 * ((2.0 * p1) + (-p0 + p2) * t + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2 + (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3)
