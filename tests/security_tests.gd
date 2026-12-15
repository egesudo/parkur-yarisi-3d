extends SceneTree
## Package 4 checks: the settings file is never trusted, and the model library only loads
## .glb/.gltf from res:// or user://.
##   godot --headless --path . -s res://tests/security_tests.gd

const TEST_PATH := "user://test_settings.json"
var passed := 0
var failed := 0


func check(name: String, ok: bool, info := "") -> void:
	if ok:
		passed += 1
	else:
		failed += 1
	print("  %s  %s  (%s)" % ["PASS" if ok else "FAIL", name, info])


func write(p: String, text: String) -> void:
	var f := FileAccess.open(p, FileAccess.WRITE)
	f.store_string(text)
	f.close()


func _guard() -> void:                          # never touch the player's real settings file
	if SettingsStore.path != TEST_PATH:
		push_error("security_tests: store path changed to " + SettingsStore.path)
		quit(1)


func load_text(text: String) -> void:
	_guard()
	write(TEST_PATH, text)
	SettingsStore.reload_file()


func _init() -> void:
	SettingsStore.path = TEST_PATH

	load_text("{ this is not json")
	check("broken JSON -> defaults", SettingsStore.get_number("audio", "master", 0.8, 0, 1) == 0.8)

	load_text('{"audio": {"master": "loud", "sfx": 5.0, "crowd": -3, "x": 1e999}, "graphics": [1]}')
	check("text instead of number -> default", SettingsStore.get_number("audio", "master", 0.8, 0, 1) == 0.8)
	check("too large -> clamped", SettingsStore.get_number("audio", "sfx", 0.9, 0, 1) == 1.0)
	check("negative -> clamped", SettingsStore.get_number("audio", "crowd", 0.7, 0, 1) == 0.0)
	var inf := SettingsStore.get_number("audio", "x", 0.5, 0, 1)
	check("infinity -> default", inf == 0.5, str(inf))
	check("section of wrong type -> default", SettingsStore.get_number("graphics", "quality", 2, 0, 3) == 2)

	load_text('{"progress": {"tips_seen": "yes"}}')
	check("bool of wrong type -> default", SettingsStore.get_bool("progress", "tips_seen", false) == false)

	load_text('{"profile": {"name": "  Ege\\u0000\\u001b[31m Kaya with a very long name ", "flag": 42}}')
	var nm := SettingsStore.get_string("profile", "name", "Sen", 16)
	check("name: control characters removed, length capped", nm.length() <= 16 and not nm.contains(String.chr(27)) and nm.begins_with("Ege"), nm)
	check("name/flag of wrong type -> default", SettingsStore.get_string("profile", "flag", "TR", 2) == "TR")

	load_text(" ".repeat(SettingsStore.MAX_BYTES + 10) + '{"audio": {"master": 0.1}}')
	check("oversized file ignored", SettingsStore.get_number("audio", "master", 0.8, 0, 1) == 0.8)

	var rec := GameSettings.clean_records({
		"res://scenes/a.tscn": 41.5, "res://scenes/b.tscn": -1, "C:/x": 10.0,
		"res://scenes/c.tscn": "fast", "res://scenes/d.tscn": 1e999, 7: 3.0})
	check("records: only valid res:// times kept", rec.size() == 1 and rec.get("res://scenes/a.tscn") == 41.5, str(rec))
	var many := {}
	for i in 500:
		many["res://r%d.tscn" % i] = 10.0
	check("records: count capped", GameSettings.clean_records(many).size() == GameSettings.MAX_RECORDS)

	# round trip: a second writer (graphics) keeps the first one's values (old bug)
	DirAccess.remove_absolute(TEST_PATH)
	SettingsStore.reload_file()
	_guard()
	SettingsStore.put("audio", "master", 0.3)
	SettingsStore.save()
	SettingsStore.put("graphics", "quality", 1)
	SettingsStore.save()
	SettingsStore.save()                              # replacing an existing file works
	SettingsStore.reload_file()
	check("save/load keeps every section",
		SettingsStore.get_number("audio", "master", 0.8, 0, 1) == 0.3
		and SettingsStore.get_number("graphics", "quality", 2, 0, 3) == 1)
	check("no temp file left", not FileAccess.file_exists(TEST_PATH + ".tmp"))

	# legacy settings.cfg: plain values migrate, an object constructor is ignored
	DirAccess.remove_absolute(TEST_PATH)
	var legacy_backup := FileAccess.get_file_as_string(SettingsStore.LEGACY_PATH)
	var had_legacy := FileAccess.file_exists(SettingsStore.LEGACY_PATH)
	write(SettingsStore.LEGACY_PATH, '[audio]\n\nmaster=0.25\nevil=Object(Node,"name":"x")\n\n[progress]\n\ntips_seen=true\nrecords={\n"res://scenes/a.tscn": 40.5\n}\n')
	SettingsStore.reload_file()
	check("legacy cfg migrated",
		SettingsStore.get_number("audio", "master", 0.8, 0, 1) == 0.25
		and SettingsStore.get_bool("progress", "tips_seen", false)
		and SettingsStore.get_dict("progress", "records").get("res://scenes/a.tscn") == 40.5)
	check("legacy object constructor dropped", not SettingsStore._section("audio").has("evil"))
	if had_legacy:
		write(SettingsStore.LEGACY_PATH, legacy_backup)
	else:
		DirAccess.remove_absolute(SettingsStore.LEGACY_PATH)
	DirAccess.remove_absolute(TEST_PATH)

	# model library paths
	var ok_paths := ["res://assets/models/a.glb", "user://models/b.gltf", "res://x/C.GLB"]
	var bad_paths := ["res://scripts/core/game_settings.gd", "res://scenes/main.tscn", "user://m.fbx",
		"C:/Windows/x.glb", "/etc/x.glb", "res://../outside.glb", "user://a/../../b.glb",
		"res://a\\b.glb", "res://", "res://.glb.gd", "http://x/y.glb"]
	var bad_ok := []
	for p in bad_paths:
		if AssetLibrary.is_allowed_path(p):
			bad_ok.append(p)
	check("allowed model paths accepted", ok_paths.all(AssetLibrary.is_allowed_path))
	check("other paths refused", bad_ok.is_empty(), str(bad_ok))
	check("registry models still resolve", not AssetLibrary.resolve_path("characters/runner_player").is_empty())

	print("=== %d passed, %d failed ===" % [passed, failed])
	quit(1 if failed > 0 else 0)
