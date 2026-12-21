extends RefCounted

const ID := "perf_probe_gpu_generated"
const DIRECTORY := "user://mods/" + ID
const MANIFEST := DIRECTORY + "/mod.json"
const MAX_PATCHES := 30


func write(plans: Array) -> String:
	var existing := FileAccess.file_exists(MANIFEST)
	if existing:
		var old: Variant = JSON.parse_string(FileAccess.get_file_as_string(MANIFEST))
		if not old is Dictionary or old.get("generated_by") != "perf_probe":
			return "generated path is already occupied"
	if plans.is_empty() and not existing:
		return "no automatic GPU matches"
	if DirAccess.make_dir_recursive_absolute(DIRECTORY) != OK:
		return "could not create generated mod folder"

	var dependencies: Array[String] = ["perf_probe"]
	var patches: Array[Dictionary] = []
	for plan: Dictionary in plans.slice(0, MAX_PATCHES):
		if not plan.mod in dependencies:
			dependencies.append(plan.mod)
		patches.append({
			"script": plan.script, "find": plan.find, "replace": plan.replace,
			"desc": "Perf Probe GPU bobbing %s (%s)" % [plan.function, plan.revision],
			"optional": true,
		})
	var stamp := JSON.stringify(patches).sha256_text().left(12)
	var document := JSON.stringify({
		"id": ID, "name": "Perf Probe GPU Offload",
		"description": "GPU visual patches generated locally by Perf Probe.",
		"version": "0.1.0+" + stamp, "generated_by": "perf_probe",
		"kind": "gameplay", "mod_api": 1, "game_version": "0.14.38",
		"dependencies": dependencies, "patches": patches,
	}, "\t") + "\n"
	if not existing or FileAccess.get_file_as_string(MANIFEST) != document:
		var temporary := "user://perf_probe_gpu_manifest.tmp"
		var file := FileAccess.open(temporary, FileAccess.WRITE)
		if file == null or not file.store_string(document):
			return "could not write generated mod"
		file.close()
		if DirAccess.rename_absolute(temporary, MANIFEST) != OK:
			return "could not replace generated manifest"
	return "%d generated GPU patches" % patches.size() if not patches.is_empty() else "no automatic GPU matches"
