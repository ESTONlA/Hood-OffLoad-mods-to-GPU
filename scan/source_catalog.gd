extends RefCounted

const MAX_SOURCE_BYTES := 384 * 1024
const MAX_MOD_SOURCE_BYTES := 8 * 1024 * 1024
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
		if id in [SELF_ID, "perf_probe_gpu_generated", "perf_probe_base_game"] or not _is_mod_id(id) or row.get("duplicate", false) \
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
			"running": row.get("running", false) or (row.get("mounted", false) and not row.get("stopped", false)),
			"root": root, "revision": row.get("sha", ""),
			"pack": pack, "canonical_mount": mounted_root == "res://mods/" + id or not row.get("mounted", false),
		})
	return result


func _is_mod_id(id: String) -> bool:
	if id.length() < 2 or id.length() > 40:
		return false
	for character: String in id:
		if character not in "abcdefghijklmnopqrstuvwxyz0123456789_":
			return false
	return true


func _add_cached_workshop(mods: Array[Dictionary], root: String) -> Array[Dictionary]:
	var downloads: Array[Dictionary] = []
	if root.is_empty():
		return downloads
	var dir := DirAccess.open(root)
	if dir == null or dir.list_dir_begin() != OK:
		return downloads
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
					var archive := _download_pack(folder)
					var use_cache := index < 0 or _needs_workshop_cache(mods[index])
					downloads.append({"item": item, "mod": data.id, "version": str(data.get("version", "")),
						"selected_source": "workshop-cache" if use_cache else mods[index].source,
						"manifest_modified": FileAccess.get_modified_time(folder.path_join("mod.json")),
						"pack_modified": FileAccess.get_modified_time(archive) if not archive.is_empty() else 0})
					if use_cache:
						var mod := {"id": data.id, "version": str(data.get("version", "")),
							"source": "workshop-cache", "running": false, "root": folder, "pack": archive,
							"canonical_mount": true}
						if index < 0:
							existing[data.id] = mods.size()
							mods.append(mod)
						else:
							mods[index] = mod
		item = dir.get_next()
	dir.list_dir_end()
	downloads.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.item < b.item)
	return downloads


func _download_pack(folder: String) -> String:
	for file: String in DirAccess.get_files_at(folder):
		if file.get_extension().to_lower() in ["zip", "pck"]:
			return folder.path_join(file)
	return ""


func _needs_workshop_cache(mod: Dictionary) -> bool:
	if mod.running or not String(mod.pack).is_empty():
		return false
	return mod.source == "workshop" or not DirAccess.dir_exists_absolute(String(mod.root))


func _read_sources(mod: Dictionary, summary: Dictionary) -> Dictionary:
	var files := {}
	var total := 0
	var root: String = mod.root
	for file: String in _list_sources(root, summary):
		var extension := file.get_extension().to_lower()
		if extension == "gd":
			var handle := FileAccess.open(file, FileAccess.READ)
			if handle != null and handle.get_length() <= MAX_SOURCE_BYTES:
				total += handle.get_length()
				if total > MAX_MOD_SOURCE_BYTES:
					summary.limited = true
					break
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
	var total := 0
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
				total += bytes.size()
				if total > MAX_MOD_SOURCE_BYTES:
					summary.limited = true
					break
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
