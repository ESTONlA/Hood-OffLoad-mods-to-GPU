extends RefCounted

const MAX_BYTES := 192 * 1024


func find(mod: Dictionary) -> Dictionary:
	var archive := {}
	var reader: ZIPReader
	var path: String = mod.pack
	if not path.is_empty():
		var folder := DirAccess.open(path.get_base_dir())
		if folder != null and not folder.is_link(path.get_file()):
			var listing := HoodModPack.list(path)
			if listing.ok:
				for entry: Dictionary in listing.entries:
					if not entry.link:
						archive[HoodMods.safe_rel(String(entry.path)).trim_prefix("mods/%s/" % mod.id)] = entry
				reader = HoodModPack.open_zip(path)
	var manifest: Variant = JSON.parse_string(_read(mod, "mod.json", archive, reader))
	var patches: Variant = manifest.get("patches") if manifest is Dictionary else null
	if patches is String:
		patches = JSON.parse_string(_read(mod, patches, archive, reader))
	if reader != null:
		reader.close()
	return _index(patches)


func _index(patches: Variant) -> Dictionary:
	var targets := {}
	if not patches is Array:
		return targets
	for patch: Variant in patches:
		if not patch is Dictionary or not patch.get("append_file") is String or not patch.get("script") is String:
			continue
		var file := HoodMods.safe_rel(patch.append_file)
		var target := String(patch.script)
		var relative := target.trim_prefix("res://")
		if file.is_empty() or not target.begins_with("res://scripts/") or target.get_extension() != "gd" \
				or HoodMods.safe_rel(relative) != relative:
			continue
		# A fragment appended more than once cannot be replaced by one exact match.
		targets[file] = "" if targets.has(file) else target
	return targets


func _read(mod: Dictionary, path: String, archive: Dictionary, reader: ZIPReader) -> String:
	var file := HoodMods.safe_rel(path)
	if file.is_empty():
		return ""
	if not String(mod.root).is_empty():
		var full := String(mod.root).path_join(file)
		var folder := DirAccess.open(full.get_base_dir())
		if folder != null and not folder.is_link(full.get_file()):
			var handle := FileAccess.open(full, FileAccess.READ)
			if handle != null and handle.get_length() <= MAX_BYTES:
				return handle.get_as_text()
	if archive.has(file):
		return HoodModPack.read(mod.pack, archive[file], MAX_BYTES, reader).get_string_from_utf8()
	return ""
