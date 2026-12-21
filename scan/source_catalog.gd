extends RefCounted

const MAX_SOURCE_BYTES := 192 * 1024
const MAX_FILES_PER_MOD := 256
const MAX_ENTRIES_PER_MOD := 4096
const SELF_ID := "perf_probe"
const WORKSHOP_DIR := "workshop/content/5165390"
const MAX_WORKSHOP_ITEMS := 256

var cancelled: Callable


func _mod_sources(rows: Array) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for row: Dictionary in rows:
		var id := String(row.get("id", ""))
		if id in [SELF_ID, "perf_probe_gpu_generated"] or not _is_mod_id(id) or row.get("duplicate", false) \
				or not String(row.get("error", "")).is_empty():
			continue
		var mounted_root := String(row.get("folder", ""))
		var root := String(row.get("path", ""))
		var pack := String(row.get("pack", ""))
		# The loader's folder is the mounted path, which already includes overlays.
		# The discovery path points to the original loose source or package.
		if not DirAccess.dir_exists_absolute(root):
			root = mounted_root if pack.is_empty() else ""
		result.append({
			"id": id, "version": row.get("version", ""), "source": row.get("source", ""),
			"running": row.get("running", false), "root": root, "revision": row.get("sha", ""),
			"pack": pack, "canonical_mount": mounted_root == "res://mods/" + id,
		})
	return result


func _is_mod_id(id: String) -> bool:
	if id.length() < 2 or id.length() > 40:
		return false
	for character: String in id:
		if character not in "abcdefghijklmnopqrstuvwxyz0123456789_":
			return false
	return true


func _add_cached_workshop(mods: Array[Dictionary], root: String) -> void:
	if root.is_empty():
		return
	var dir := DirAccess.open(root)
	if dir == null or dir.list_dir_begin() != OK:
		return
	var existing := {}
	for index in mods.size():
		existing[mods[index].id] = index
	var item := dir.get_next()
	var scanned := 0
	while not item.is_empty() and scanned < MAX_WORKSHOP_ITEMS and not cancelled.call():
		scanned += 1
		if dir.current_is_dir() and item.is_valid_int() and not dir.is_link(item):
			var folder := root.path_join(item)
			var manifest := FileAccess.open(folder.path_join("mod.json"), FileAccess.READ)
			if manifest != null and manifest.get_length() <= 65536:
				var data: Variant = JSON.parse_string(manifest.get_as_text())
				if data is Dictionary and data.get("id") is String and _is_mod_id(data.id) and data.id != SELF_ID:
					var index := int(existing.get(data.id, -1))
					if index < 0 or _needs_workshop_cache(mods[index]):
						var packs := DirAccess.get_files_at(folder)
						var archive := ""
						for file: String in packs:
							if file.get_extension().to_lower() in ["zip", "pck"]:
								archive = folder.path_join(file)
								break
						var mod := {"id": data.id, "version": str(data.get("version", "")),
							"source": "workshop-cache", "running": false, "root": folder, "pack": archive}
						if index < 0:
							existing[data.id] = mods.size()
							mods.append(mod)
						else:
							mods[index] = mod
		item = dir.get_next()
	dir.list_dir_end()


func _needs_workshop_cache(mod: Dictionary) -> bool:
	return (not DirAccess.dir_exists_absolute(String(mod.root))
		or (mod.source == "workshop" and not mod.running and String(mod.pack).is_empty()))


func _read_sources(mod: Dictionary, summary: Dictionary) -> Dictionary:
	var files := {}
	var root: String = mod.root
	for file: String in _list_sources(root, summary):
		var extension := file.get_extension().to_lower()
		if extension == "gd":
			var handle := FileAccess.open(file, FileAccess.READ)
			if handle != null and handle.get_length() <= MAX_SOURCE_BYTES:
				files[file.trim_prefix(root).trim_prefix("/")] = handle.get_as_text()
			else:
				summary.skipped_sources += 1
		else:
			summary.shaders += 1
	if files.is_empty() and not String(mod.get("pack", "")).is_empty():
		_read_pack_sources(mod.pack, mod.id, files, summary)
	return files


func _read_pack_sources(path: String, mod_id: String, files: Dictionary, summary: Dictionary) -> void:
	var directory := DirAccess.open(path.get_base_dir())
	if directory == null or directory.is_link(path.get_file()):
		return
	var pack := HoodModPack.list(path)
	if not pack.ok:
		summary["archive_readable"] = false
		return
	summary["archive_readable"] = true
	var reader := HoodModPack.open_zip(path)
	var prefix := "mods/" + mod_id + "/"
	var candidates := 0
	for entry: Dictionary in pack.entries:
		if cancelled.call():
			break
		var file := HoodMods.safe_rel(String(entry.path)).trim_prefix(prefix)
		if file.is_empty() or entry.link:
			continue
		var extension := file.get_extension().to_lower()
		if extension not in ["gd", "gdshader", "glsl", "gdc"]:
			continue
		candidates += 1
		if candidates > MAX_FILES_PER_MOD:
			summary.limited = true
			break
		if extension == "gdc":
			summary.skipped_sources += 1
		elif extension != "gd":
			summary.shaders += 1
		elif not files.has(file):
			var bytes := HoodModPack.read(path, entry, MAX_SOURCE_BYTES, reader)
			if bytes.is_empty():
				summary.skipped_sources += 1
			else:
				files[file] = bytes.get_string_from_utf8()
	if reader != null:
		reader.close()


func _list_sources(root: String, summary: Dictionary) -> Array[String]:
	var files: Array[String] = []
	summary["readable_root"] = not root.is_empty() and DirAccess.dir_exists_absolute(root)
	if not summary.readable_root:
		return files
	var pending: Array[String] = [root]
	var visited := 0
	while not pending.is_empty():
		if cancelled.call():
			break
		var path: String = pending.pop_back()
		var dir := DirAccess.open(path)
		if dir == null or dir.list_dir_begin() != OK:
			continue
		var name := dir.get_next()
		while not name.is_empty():
			visited += 1
			if not name.begins_with(".") and not dir.is_link(name):
				var child := path.path_join(name)
				if dir.current_is_dir():
					pending.append(child)
				elif name.get_extension().to_lower() in ["gd", "gdshader", "glsl", "gdc"]:
					if name.get_extension().to_lower() == "gdc":
						summary.skipped_sources += 1
					else:
						files.append(child)
			if visited >= MAX_ENTRIES_PER_MOD or files.size() >= MAX_FILES_PER_MOD:
				summary.limited = true
				break
			name = dir.get_next()
		dir.list_dir_end()
		if summary.limited:
			break
	files.sort()
	return files
