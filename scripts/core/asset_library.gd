class_name AssetLibrary
extends RefCounted
## Modular asset loader. All visuals are requested by id ("characters/runner_player",
## "environment/ramp", ...) and resolved through res://assets/asset_registry.json.
##
## Resolution order for an entry:
##   1. "path"      -> your own model (imported by the editor, or loaded raw at runtime)
##                     only .glb / .gltf under res:// or user:// (see is_allowed_path)
##   2. "fallback"  -> procedurally generated model (tools/blender/generate_models.py)
##   3. nothing     -> an empty Node3D + a warning (the game never crashes on a missing model)
##
## Works in the editor (tool scripts) and in game, because it is a static class.

const REGISTRY_PATH := "res://assets/asset_registry.json"
const MODEL_ROOTS := ["res://", "user://"]
const MODEL_EXTENSIONS := ["glb", "gltf"]

static var _registry: Dictionary = {}
static var _scene_cache: Dictionary = {}   # resolved path -> PackedScene


static func reload_registry() -> void:
	_registry.clear()
	_scene_cache.clear()
	var text := FileAccess.get_file_as_string(REGISTRY_PATH)
	if text.is_empty():
		push_error("AssetLibrary: cannot read %s" % REGISTRY_PATH)
		return
	var data = JSON.parse_string(text)
	if typeof(data) != TYPE_DICTIONARY:
		push_error("AssetLibrary: %s is not valid JSON" % REGISTRY_PATH)
		return
	_registry = data


## Returns the registry entry for "category/name" (empty dictionary if unknown).
static func get_entry(asset_id: String) -> Dictionary:
	if _registry.is_empty():
		reload_registry()
	var parts := asset_id.split("/", false, 1)
	if parts.size() != 2:
		push_warning("AssetLibrary: asset id must look like 'category/name', got '%s'" % asset_id)
		return {}
	var category = _registry.get(parts[0], {})
	if typeof(category) != TYPE_DICTIONARY:
		return {}
	var entry = category.get(parts[1], {})
	return entry if typeof(entry) == TYPE_DICTIONARY else {}


## A model path the game may load: a .glb/.gltf inside res:// or user://, no "..", no backslash.
## Anything else (scripts, scenes, other formats, absolute disk paths) is refused.
static func is_allowed_path(p: String) -> bool:
	if p.length() > 512 or p.contains("\\") or p.split("/").has(".."):
		return false
	if not MODEL_EXTENSIONS.has(p.get_extension().to_lower()):
		return false
	for root in MODEL_ROOTS:
		if p.begins_with(root) and p.length() > root.length():
			return true
	return false


## Which file will actually be used for this id ("" when nothing exists).
static func resolve_path(asset_id: String) -> String:
	var entry := get_entry(asset_id)
	for key in ["path", "fallback"]:
		var v = entry.get(key, "")
		if not v is String or v.is_empty():
			continue
		var p: String = v
		if not is_allowed_path(p):
			push_warning("AssetLibrary: '%s' refused for '%s' (only .glb/.gltf in res:// or user://)" % [p, asset_id])
			continue
		if ResourceLoader.exists(p) or FileAccess.file_exists(p):
			return p
	return ""


## True when the user-provided model is used (not the generated fallback).
static func is_custom(asset_id: String) -> bool:
	var p = get_entry(asset_id).get("path", "")
	return p is String and not p.is_empty() and resolve_path(asset_id) == p


## Instantiates the model for asset_id wrapped in a "Model" Node3D that applies the
## registry's scale / offset / rotation_y fixes.
static func instantiate(asset_id: String) -> Node3D:
	var root := Node3D.new()
	root.name = "Model"
	var entry := get_entry(asset_id)
	var path := resolve_path(asset_id)
	if path.is_empty():
		push_warning("AssetLibrary: no model found for '%s' (add it to assets/models and %s)" % [asset_id, REGISTRY_PATH])
		return root
	var model := _load_scene(path)
	if model == null:
		push_warning("AssetLibrary: failed to load '%s' for '%s'" % [path, asset_id])
		return root
	root.add_child(model)
	var s: float = float(entry.get("scale", 1.0))
	var off = entry.get("offset", [0, 0, 0])
	var offset := Vector3(off[0], off[1], off[2]) if typeof(off) == TYPE_ARRAY and off.size() == 3 else Vector3.ZERO
	var target_h := float(entry.get("target_height", 0.0))
	if target_h > 0.0:
		# any downloaded character: scale it to the target height and stand its feet on y = 0
		var box := _rest_aabb(model)
		if box.size.y > 0.01:
			s = target_h / box.size.y
			offset.y += -box.position.y * s
	root.scale = Vector3.ONE * s
	root.position = offset
	root.rotation_degrees.y = float(entry.get("rotation_y", 0.0))
	root.set_meta("asset_id", asset_id)
	root.set_meta("asset_path", path)
	return root


## Bounding box of every mesh under `node` in its rest pose, in `node`'s space (works before the
## node is in the scene tree).
static func _rest_aabb(node: Node3D) -> AABB:
	var box := AABB()
	var first := true
	for mi in node.find_children("*", "MeshInstance3D", true, false):
		var xf := Transform3D.IDENTITY
		var n: Node = mi
		while n != null and n != node:
			if n is Node3D:
				xf = (n as Node3D).transform * xf
			n = n.get_parent()
		var b: AABB = xf * (mi as MeshInstance3D).get_aabb()
		box = b if first else box.merge(b)
		first = false
	return box


## Animation name mapping for characters: logical state ("run") -> clip name in the model.
static func get_animation_map(asset_id: String) -> Dictionary:
	var m = get_entry(asset_id).get("animations", {})
	return m if typeof(m) == TYPE_DICTIONARY else {}


static func _load_scene(path: String) -> Node:
	if not is_allowed_path(path):
		return null
	if _scene_cache.has(path):
		return (_scene_cache[path] as PackedScene).instantiate()
	# Imported by the editor -> normal resource path (fast, preferred).
	if ResourceLoader.exists(path):
		var res = ResourceLoader.load(path, "PackedScene")
		if res is PackedScene:
			_scene_cache[path] = res
			return res.instantiate()
	# Not imported yet (file dropped in while the editor was closed) -> load raw glTF.
	if FileAccess.file_exists(path):
		var doc := GLTFDocument.new()
		var state := GLTFState.new()
		if doc.append_from_file(path, state) == OK:
			var node := doc.generate_scene(state)
			if node:
				var packed := PackedScene.new()
				if packed.pack(node) == OK:
					_scene_cache[path] = packed
				return node
	return null
