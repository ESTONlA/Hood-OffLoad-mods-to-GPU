extends RefCounted

const TEMPLATE := "res://mods/perf_probe/gpu/bob.gd"
const RULE := "multimesh sine bob"

var _loop: RegEx
var _functions := RegEx.create_from_string("(?m)^func ([A-Za-z_][A-Za-z_0-9]*)\\(")
var _unsafe := RegEx.create_from_string("\\b(?:rpc|rpc_id|move_and_slide|intersect_ray|set_collision_layer|get_instance_transform|set_buffer|global_transform)\\b")


func _init() -> void:
	var number := "[-+]?(?:[0-9]+(?:\\.[0-9]+)?|\\.[0-9]+)"
	var identifier := "[A-Za-z_][A-Za-z_0-9]*"
	_loop = RegEx.create_from_string("\\r?\\n".join([
		"(?m)^func (?<fn>%s)\\((?<clock>%s): float\\) -> void:" % [identifier, identifier],
		"\\tfor (?<index>%s) in (?<poses>%s)\\.size\\(\\):" % [identifier, identifier],
		"\\t\\tvar (?<pose>%s) := \\k<poses>\\[\\k<index>\\]" % identifier,
		"\\t\\t\\k<pose>\\.origin\\.y \\+= sin\\(\\k<clock> \\* (?<speed>%s) \\+ float\\(\\k<index>\\) \\* (?<step>%s)\\) \\* (?<amount>%s)" % [number, number, number],
		"\\t\\tmultimesh\\.set_instance_transform\\(\\k<index>, \\k<pose>\\)(?=\\r?$)",
	]))


func recognize(source: String, clean: String, mod: Dictionary, file: String) -> Dictionary:
	if not mod.running or not mod.get("canonical_mount", false):
		return {}
	if clean.strip_edges().get_slice("\n", 0).strip_edges() != "extends MultiMeshInstance3D" or _unsafe.search(clean):
		return {}
	if "multimesh = MultiMesh.new()" not in clean or file.get_extension() != "gd":
		return {}
	var matches := _loop.search_all(clean)
	if matches.size() != 1:
		return {}
	var match_: RegExMatch = matches[0]
	var exact := match_.get_string()
	if source.count(exact) != 1 or not _only_setup_uses_mesh(clean, match_):
		return {}
	var tail := clean.substr(match_.get_end()).strip_edges(false, true)
	for line: String in tail.split("\n"):
		if line.strip_edges().is_empty():
			continue
		if line.begins_with("\t") or line.begins_with(" "):
			return {}
		break
	var speed := float(match_.get_string("speed"))
	var step := float(match_.get_string("step"))
	var amount := float(match_.get_string("amount"))
	if speed <= 0.0 or speed > 16.0 or absf(step) > 16.0 or absf(amount) > 2.0 or amount == 0.0:
		return {}
	var first_break := exact.find("\n")
	if exact[first_break - 1] == "\r":
		first_break -= 1
	var guard := "\n\tif preload(\"%s\").apply(self, %s, %s, %s, %s, %s, \"%s\"):\n\t\treturn" % [
		TEMPLATE, match_.get_string("poses"), match_.get_string("clock"),
		match_.get_string("speed"), match_.get_string("step"), match_.get_string("amount"),
		String(mod.version).c_escape(),
	]
	return {
		"mod": mod.id, "file": file, "function": match_.get_string("fn"), "rule": RULE,
		"revision": source.sha256_text().left(16),
		"script": "res://mods/%s/%s" % [mod.id, file],
		"find": exact, "replace": exact.insert(first_break, guard),
	}


func _only_setup_uses_mesh(clean: String, match_: RegExMatch) -> bool:
	var poses := match_.get_string("poses")
	var state := RegEx.create_from_string("\\b(?:multimesh|%s)\\b" % poses)
	var declarations := _functions.search_all(clean)
	var found_setup := false
	for index in declarations.size():
		var entry: RegExMatch = declarations[index]
		if entry.get_start() == match_.get_start():
			continue
		var end := declarations[index + 1].get_start() if index + 1 < declarations.size() else clean.length()
		var body := clean.substr(entry.get_end(), end - entry.get_end())
		if entry.get_string(1) == "_ready":
			found_setup = "multimesh = MultiMesh.new()" in body
		elif state.search(body):
			return false
	return found_setup
