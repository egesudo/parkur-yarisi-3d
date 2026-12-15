class_name SettingsStore
extends RefCounted
## One JSON file (user://settings.json) shared by the Settings and Graphics autoloads:
##   { "audio": {...}, "controls": {...}, "graphics": {...}, "progress": {...} }
## The file is never trusted: a missing, oversized or broken file gives an empty store, and every
## getter checks the type, rejects NaN/inf and clamps to the caller's range, so an edited file can
## only ever produce valid values. Writes go to a temp file that then replaces the old one, so a
## crash mid-write cannot leave a half-written file.
## An old user://settings.cfg is migrated once; it is read as plain text (numbers, booleans and
## JSON-like dictionaries only), never through ConfigFile, which can build objects.

const LEGACY_PATH := "user://settings.cfg"
const MAX_BYTES := 65536

static var path := "user://settings.json"      ## tests point this elsewhere
static var _data: Dictionary = {}
static var _loaded := false


static func reload_file() -> void:
	_loaded = true
	_data = _read()


static func _store() -> Dictionary:
	if not _loaded:
		reload_file()
	return _data


static func _read() -> Dictionary:
	var text := ""
	var legacy := false
	if FileAccess.file_exists(path):
		text = _read_text(path)
	elif FileAccess.file_exists(LEGACY_PATH):
		text = _read_text(LEGACY_PATH)
		legacy = true
	if text.is_empty():
		return {}
	var d = _parse_legacy(text) if legacy else JSON.parse_string(text)
	if not d is Dictionary:
		push_warning("Settings: %s is damaged, using defaults" % path)
		return {}
	return d


static func _read_text(p: String) -> String:
	var f := FileAccess.open(p, FileAccess.READ)
	if f == null:
		return ""
	if f.get_length() > MAX_BYTES:
		push_warning("Settings: %s is too large, ignored" % p)
		return ""
	return f.get_as_text()


## settings.cfg -> dictionary. Only "key=value" lines whose value is valid JSON are kept
## (Godot writes numbers, true/false and string-keyed dictionaries in a JSON-compatible way).
static func _parse_legacy(text: String) -> Dictionary:
	var out := {}
	var section := ""
	var re := RegEx.create_from_string("(?ms)^\\[(\\w+)\\]|^(\\w+)=(\\{.*?^\\}|[^\\n]*)")
	for m in re.search_all(text):
		if not m.get_string(1).is_empty():
			section = m.get_string(1)
			out[section] = {}
		elif not section.is_empty():
			var v = JSON.parse_string(m.get_string(3).strip_edges())
			if v is float or v is bool or v is Dictionary:
				out[section][m.get_string(2)] = v
	return out


static func _section(section: String) -> Dictionary:
	var s = _store().get(section)
	return s if s is Dictionary else {}


## A number in [lo, hi]; `def` when missing, not a number, NaN or infinite.
static func get_number(section: String, key: String, def: float, lo: float, hi: float) -> float:
	var v = _section(section).get(key)
	if (v is float or v is int) and is_finite(float(v)):
		return clampf(float(v), lo, hi)
	return def


static func get_bool(section: String, key: String, def: bool) -> bool:
	var v = _section(section).get(key)
	return v if v is bool else def


## A text of at most `max_len` characters, control characters removed; `def` when missing / not text.
static func get_string(section: String, key: String, def: String, max_len: int) -> String:
	var v = _section(section).get(key)
	if not v is String:
		return def
	var out := ""
	for ch in (v as String):
		if ch.unicode_at(0) >= 32 and ch.unicode_at(0) != 127:
			out += ch
	out = out.strip_edges().left(max_len)
	return out if not out.is_empty() else def


static func get_dict(section: String, key: String) -> Dictionary:
	var v = _section(section).get(key)
	return v if v is Dictionary else {}


## Sets a value in memory; call save() to write.
static func put(section: String, key: String, value: Variant) -> void:
	var d := _store()
	if not d.get(section) is Dictionary:
		d[section] = {}
	d[section][key] = value


static func save() -> void:
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		push_warning("Settings: cannot write %s" % tmp)
		return
	f.store_string(JSON.stringify(_store(), "\t"))
	f.close()
	if DirAccess.rename_absolute(tmp, path) != OK:    # platforms that refuse to replace
		DirAccess.remove_absolute(path)
		DirAccess.rename_absolute(tmp, path)
