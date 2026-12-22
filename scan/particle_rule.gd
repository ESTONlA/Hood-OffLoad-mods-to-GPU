extends RefCounted

const RUNTIME := "res://mods/perf_probe/gpu/particles.gd"
const RULE := "cosmetic one-shot particles"
const IDENTIFIER := "[A-Za-z_][A-Za-z_0-9]*"
const OPTIONS := ["name", "emitting", "one_shot", "explosiveness", "randomness", "amount", "lifetime",
	"mesh", "direction", "spread", "initial_velocity_min", "initial_velocity_max", "gravity",
	"damping_min", "damping_max", "scale_amount_min", "scale_amount_max", "local_coords",
	"color_ramp", "color_initial_ramp", "cast_shadow"]

var _functions := RegEx.create_from_string("(?m)^(?:static )?func ([A-Za-z_][A-Za-z_0-9]*)\\(")
var _emitters := RegEx.create_from_string("(?m)^\\tvar (%s) := CPUParticles3D\\.new\\(\\)\\r?$" % IDENTIFIER)
var _fields := RegEx.create_from_string("(?m)^var (%s): CPUParticles3D[\\t ]*\\r?$" % IDENTIFIER)
var _factory_signature := RegEx.create_from_string("(?m) -> CPUParticles3D:(?=\\r?$)")


func recognize(source: String, clean: String, mod: Dictionary, file: String) -> Array[Dictionary]:
	var plans: Array[Dictionary] = []
	if not mod.get("canonical_mount", false) or not clean.strip_edges().begins_with("extends ") \
			or file.get_extension() != "gd" or "CPUParticles3D.new()" not in clean:
		return plans
	var functions := _functions.search_all(clean)
	for index in functions.size():
		var function: RegExMatch = functions[index]
		if function.get_string().begins_with("static "):
			continue
		var stop := functions[index + 1].get_start() if index + 1 < functions.size() else clean.length()
		var start := function.get_start()
		var edits: Array[Dictionary] = []
		var factory := _factory_signature.search(clean, start, stop)
		var emitters := _emitters.search_all(clean, function.get_end(), stop)
		if emitters.is_empty():
			continue
		for emitter: RegExMatch in emitters:
			edits.append_array(_emitter_edits(clean, emitter, stop, mod.version, factory != null))
		if edits.is_empty():
			continue
		if factory != null:
			var fields := _factory_fields(clean, function.get_string(1))
			if not function.get_string(1).begins_with("_") or emitters.size() != 1 \
					or fields.is_empty() or not _factory_returns(clean, factory, emitters[0], stop):
				continue
			edits.append({"at": factory.get_start(), "end": factory.get_end(), "replacement": " -> Variant:"})
			for field: RegExMatch in fields:
				edits.append({"at": field.get_start(), "end": field.get_end() - int(field.get_string().ends_with("\r")),
					"replacement": "var " + field.get_string(1)})
		var plan := _plan(source, mod.id, file, function.get_string(1), emitters[0].get_start(), edits)
		if not plan.is_empty():
			plans.append(plan)
	return plans


func _emitter_edits(clean: String, emitter: RegExMatch, end: int, version: String, factory: bool) -> Array[Dictionary]:
	var name := emitter.get_string(1)
	var node := RegEx.create_from_string("\\b%s\\b" % name)
	var attachment := RegEx.create_from_string("(?m)^\\tadd_child\\(%s\\)\\r?$" % name).search_all(clean, emitter.get_end(), end)
	if attachment.size() != 1:
		return []
	var attach: RegExMatch = attachment[0]
	var setup := clean.substr(emitter.get_end(), attach.get_start() - emitter.get_end())
	var option := RegEx.create_from_string("^%s\\.(%s) =(?: .+)?$" % [name, IDENTIFIER])
	if "%s.one_shot = true" % name not in setup or "%s.mesh = " % name not in setup:
		return []
	for line: String in setup.split("\n"):
		if node.search(line) == null:
			continue
		var property := option.search(line.strip_edges())
		if property == null or property.get_string(1) not in OPTIONS or node.search_all(line).size() != 1:
			return []
	var tail := clean.substr(attach.get_end(), end - attach.get_end())
	var cleanup := RegEx.create_from_string("^get_tree\\(\\)\\.create_timer\\([0-9.]+, false\\)\\.timeout\\.connect\\(%s\\.queue_free\\)$" % name)
	var has_cleanup := false
	for line: String in tail.split("\n"):
		if node.search(line) == null:
			continue
		var statement := line.strip_edges()
		if cleanup.search(statement) != null:
			has_cleanup = true
		elif statement != ("%s.emitting = true" % name if not factory else "return %s" % name):
			return []
	if not factory and not has_cleanup:
		return []
	var newline := "\r\n" if emitter.get_string().ends_with("\r") else "\n"
	return [
		{"at": emitter.get_start(), "end": emitter.get_start() + ("\tvar %s :=" % name).length(),
			"replacement": "\tvar %s: Variant =" % name},
		{"at": attach.get_start(), "end": attach.get_end(),
			"replacement": "\t%s = preload(\"%s\").convert(self, %s, %s)%s%s" % [
				name, RUNTIME, name, JSON.stringify(version), newline, attach.get_string(),
			]},
	]


func _factory_returns(clean: String, signature: RegExMatch, emitter: RegExMatch, end: int) -> bool:
	var body := clean.substr(signature.get_end(), end - signature.get_end()).strip_edges(false, true)
	return body.ends_with("\treturn " + emitter.get_string(1))


func _factory_fields(clean: String, method: String) -> Array[RegExMatch]:
	var fields: Array[RegExMatch] = []
	var calls := RegEx.create_from_string("\\b%s\\s*\\(" % method).search_all(clean)
	for field: RegExMatch in _fields.search_all(clean):
		var name := field.get_string(1)
		var factory_call := RegEx.create_from_string("^%s = %s\\(" % [name, method])
		var node := RegEx.create_from_string("\\b%s\\b" % name)
		var assigned := 0
		for line: String in clean.split("\n"):
			if node.search(line) == null:
				continue
			var statement := line.strip_edges()
			if factory_call.search(statement) != null and node.search_all(line).size() == 1:
				assigned += 1
			elif statement != "var %s: CPUParticles3D" % name and statement != "%s.restart()" % name \
					and not (statement.begins_with("%s.position = " % name) and node.search_all(line).size() == 1):
				assigned = -100
		if assigned == 1:
			fields.append(field)
	return fields if calls.size() == fields.size() + 1 else []


func _plan(source: String, mod_id: String, file: String, function: String, line_start: int, edits: Array[Dictionary]) -> Dictionary:
	edits.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.at < b.at)
	var start: int = edits.front().at
	var end: int = edits.back().end
	if end - start > 24000 or start == end:
		return {}
	var original := source.substr(start, end - start)
	var replacement := original
	for index in range(edits.size() - 1, -1, -1):
		var edit: Dictionary = edits[index]
		replacement = replacement.left(edit.at - start) + edit.replacement + replacement.substr(edit.end - start)
	return {"mod": mod_id, "file": file, "function": function, "rule": RULE,
		"line": source.left(line_start).count("\n") + 1, "revision": source.sha256_text().left(16),
		"script": "res://mods/%s/%s" % [mod_id, file], "find": original, "replace": replacement}
