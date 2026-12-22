extends RefCounted

const PatchOutput = preload("../scan/patch_output.gd")
const ID := "perf_probe_base_game"
const DIRECTORY := "user://mods/" + ID
const MANIFEST := DIRECTORY + "/mod.json"
const PATCHES := "res://mods/perf_probe/base_game/patches.json"

var _version := ""
var _error := ""


func install() -> void:
	var patches: Variant = JSON.parse_string(FileAccess.get_file_as_string(PATCHES))
	if not patches is Array or patches.is_empty():
		_error = "patch data is unavailable"
		return
	var existing_source := ""
	if FileAccess.file_exists(MANIFEST):
		existing_source = FileAccess.get_file_as_string(MANIFEST)
		var existing: Variant = JSON.parse_string(existing_source)
		if not existing is Dictionary or existing.get("generated_by") != "perf_probe":
			_error = "companion folder is already in use"
			return
	_version = "0.1.0+" + JSON.stringify(patches).sha256_text().left(12)
	var document := JSON.stringify({
		"id": ID, "name": "Perf Probe Base Game",
		"description": "Stock HOOD traffic, pedestrian LOD, lighting and rain performance patches.",
		"version": _version, "generated_by": "perf_probe", "game_version": "0.14.38",
		"kind": "gameplay", "mod_api": 1, "dependencies": ["perf_probe"], "patches": patches,
	}, "\t") + "\n"
	if existing_source == document:
		return
	if DirAccess.make_dir_recursive_absolute(DIRECTORY) != OK or not PatchOutput.write_atomic(
			MANIFEST, document, "user://perf_probe_base_game_manifest.tmp"):
		_error = "could not write companion manifest"


func status(loader: Node) -> String:
	if not _error.is_empty():
		return _error
	if loader != null and loader.has_method(&"mod"):
		var row: Dictionary = loader.call(&"mod", ID)
		var loaded := String(row.get("loaded_version", "")).replace("+", ".")
		if row.get("mounted", false) and not row.get("stopped", false):
			if not String(row.get("patch_error", "")).is_empty():
				return "check the mod log for skipped patches"
			return "companion loaded" if loaded == _version.replace("+", ".") else "restart to update companion"
	return "enable Perf Probe Base Game and restart"
