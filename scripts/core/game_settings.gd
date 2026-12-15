class_name GameSettings
extends Node
## Player settings and progress (autoload "Settings"), saved in user://settings.json next to the
## graphics quality (see SettingsStore). Every value read from the file is type-checked and
## clamped, so a damaged or edited file can only ever produce in-range values.

signal changed

const MAX_RECORDS := 64
const MAX_TIME := 36000.0                       ## a record longer than 10 h is not a record
const RANGES := {
	# key: [section, default, min, max]
	"master": ["audio", 0.8, 0.0, 1.0],
	"sfx": ["audio", 0.9, 0.0, 1.0],
	"crowd": ["audio", 0.7, 0.0, 1.0],
	"mouse": ["controls", 1.0, 0.25, 2.5],     ## mouse sensitivity multiplier
	"shake": ["controls", 1.0, 0.0, 1.0],      ## camera shake amount (0 = off)
	"fov": ["controls", 70.0, 60.0, 90.0],
	"first_person": ["controls", 1.0, 0.0, 1.0],   ## 1 = head-cam (default in lane races)
	"hurdle_assist": ["controls", 1.0, 0.0, 1.0],  ## 1 = take-off mark + early jump held to the ideal point
}

var values := {}
var tips_seen := false
var records := {}                               # course scene path -> best time (s)


func _ready() -> void:
	for k in RANGES:
		var r: Array = RANGES[k]
		values[k] = SettingsStore.get_number(r[0], k, r[1], r[2], r[3])
	tips_seen = SettingsStore.get_bool("progress", "tips_seen", false)
	records = clean_records(SettingsStore.get_dict("progress", "records"))


## Keeps only "res://...": positive finite time entries (at most MAX_RECORDS).
static func clean_records(rec: Dictionary) -> Dictionary:
	var out := {}
	for key in rec:
		var t = rec[key]
		if out.size() >= MAX_RECORDS:
			break
		if key is String and key.begins_with("res://") and key.length() < 256 \
				and (t is float or t is int) and is_finite(float(t)) and t > 0.0 and t < MAX_TIME:
			out[key] = float(t)
	return out


func get_value(key: String) -> float:
	return values.get(key, 0.0)


func set_value(key: String, v: float) -> void:
	var r: Array = RANGES[key]
	values[key] = clampf(v, r[2], r[3])
	changed.emit()
	if not _save_pending:                       # a dragged slider writes the file once
		_save_pending = true
		get_tree().create_timer(0.5, true).timeout.connect(func():
			_save_pending = false
			save())


var _save_pending := false


func mark_tips_seen() -> void:
	if not tips_seen:
		tips_seen = true
		save()


## Records a finish time; returns true for a new personal best.
func submit_time(course_key: String, t: float) -> bool:
	if not (t > 0.0 and t < MAX_TIME):           # also rejects NaN
		return false
	if records.has(course_key) and records[course_key] <= t:
		return false
	records[course_key] = t
	save()
	return true


func save() -> void:
	for k in RANGES:
		SettingsStore.put(RANGES[k][0], k, values[k])
	SettingsStore.put("progress", "tips_seen", tips_seen)
	SettingsStore.put("progress", "records", records)
	SettingsStore.save()
