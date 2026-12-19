class_name AutoQuality
extends Node
## Browser only: when a race runs slowly and the player never chose a graphics quality, tries the
## Low preset and keeps it only if it really helps. Where the time goes differs per machine: a
## weak GPU gains a lot, a machine limited by the browser's own overhead gains nothing, and then
## the picture goes back to what it was and is left alone. One try per visit; any choice by the
## player (pause menu, F4) ends it. Nothing is saved.

const SLOW_FPS := 28.0                ## below this a race does not feel smooth
const WINDOW := 4.0                   ## s per measurement
const SETTLE := 1.5                   ## s ignored after a change
const MIN_GAIN := 1.15                ## the lower quality must give at least 15 % more fps

enum Phase { WATCH, TRY, DONE }

var phase := Phase.WATCH
var _before := 0.0                    # fps at the normal quality
var _slow := 0                        # slow windows in a row
var _t := 0.0
var _frames := 0
var _skip := SETTLE
var _last_us := 0
var _old := 0
var _mgr: RaceManager


## true where this belongs: browser, and no quality saved by the player
static func wanted() -> bool:
	return OS.has_feature("web") and SettingsStore.get_number("graphics", "quality", -1, -1, 3) < 0


func stop() -> void:
	phase = Phase.DONE
	set_process(false)


func _process(_delta: float) -> void:
	# wall clock: the engine's delta is capped when a frame is very slow
	var now := Time.get_ticks_usec()
	var dt := (now - _last_us) / 1e6
	_last_us = now
	if _mgr == null:
		_mgr = get_tree().get_first_node_in_group(&"race_manager") as RaceManager
	if _mgr == null or _mgr.state != RaceManager.RaceState.RACING or dt > 1.0:
		_restart()                    # only a running race counts (not menus, not a hidden tab)
		return
	if _skip > 0.0:
		_skip -= dt
		return
	_t += dt
	_frames += 1
	if _t >= WINDOW:
		var fps := _frames / _t
		_t = 0.0
		_frames = 0
		window(fps)


func _restart() -> void:
	_t = 0.0
	_frames = 0
	_slow = 0
	_skip = SETTLE


## one measured window of racing
func window(fps: float) -> void:
	var gfx := get_parent()
	match phase:
		Phase.WATCH:
			_slow = _slow + 1 if fps < SLOW_FPS else 0
			_before = fps if _slow <= 1 else (_before + fps) * 0.5
			if _slow >= 2:
				_old = gfx.quality
				if _old == 0:
					stop()
					return
				phase = Phase.TRY
				_skip = SETTLE
				gfx.use_quality(0)
		Phase.TRY:
			var keep := fps >= _before * MIN_GAIN
			print("[auto quality] %.0f -> %.0f fps: %s" % [_before, fps, "keeps Low" if keep else "no real gain, back to %s" % gfx.NAMES[_old]])
			if not keep:
				gfx.use_quality(_old)
			stop()
