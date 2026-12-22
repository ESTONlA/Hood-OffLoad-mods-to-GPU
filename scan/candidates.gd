extends RefCounted

const GPU_PATHS := {
	"per-instance rendering updates": "Shader animation with instance ID or custom instance data",
	"per-object shader parameters": "A shared uniform for common inputs, with per-instance values for differences",
	"CPU pixel loop": "A texture shader or batched compute when the output stays on the GPU",
	"CPU mesh construction": "Vertex shader deformation if the mesh topology stays fixed",
	"CanvasItem draw loop": "Batch compatible draw commands or reuse a texture when the drawing is stable",
}

var _top_level := RegEx.create_from_string("(?m)^[^\\s)\\]}]")
var _drawing := RegEx.create_from_string("(?:^|\\.)draw_(?:arc|circle|line|multiline|polygon|polyline|rect|texture(?:_rect)?)\\s*\\(")


func inspect(cleaned: String, mod_id: String, path: String, declarations: RegEx,
		loops: RegEx, calls: RegEx, gameplay: RegEx) -> Array[Dictionary]:
	var functions := declarations.search_all(cleaned)
	var blocks := {}
	var reachable := {}
	var redraw := {}
	var setup := {}
	var next: Array[String] = []
	var draw_roots: Array[String] = []
	var setup_roots: Array[String] = []
	var line := 1
	var previous := 0
	for index in functions.size():
		var function: RegExMatch = functions[index]
		var start := function.get_start()
		var finish := functions[index + 1].get_start() if index + 1 < functions.size() else cleaned.length()
		var boundary := _top_level.search(cleaned, function.get_end(), finish)
		if boundary != null:
			finish = boundary.get_start()
		line += cleaned.count("\n", previous, start) if start > previous else 0
		previous = start
		var name := function.get_string(1)
		blocks[name] = {"body": cleaned.substr(start, finish - start), "line": line}
		if name in ["_process", "_physics_process"]:
			next.append(name)
		elif name == "_draw":
			draw_roots.append(name)
		elif name in ["_init", "_ready", "_mod_init"]:
			setup_roots.append(name)
	_trace(blocks, next, reachable, calls)
	_trace(blocks, draw_roots, redraw, calls)
	_trace(blocks, setup_roots, setup, calls)

	var result: Array[Dictionary] = []
	for name: String in blocks:
		var block: Dictionary = blocks[name]
		var body: String = block.body
		var guarded := gameplay.search(body) != null
		var loop_indent := -1
		var seen := {}
		var lines := body.split("\n")
		for index in range(1, lines.size()):
			var statement := lines[index].strip_edges()
			if statement.is_empty():
				continue
			var indent := lines[index].length() - lines[index].strip_edges(true, false).length()
			if loop_indent >= 0 and indent <= loop_indent:
				loop_indent = -1
			if loops.search(lines[index]) != null and loop_indent < 0:
				loop_indent = indent
			if loop_indent < 0:
				continue
			var category := _category(statement)
			if category.is_empty() or seen.has(category):
				continue
			seen[category] = true
			var frequent := reachable.has(name)
			var cadence := "unverified caller or cadence"
			if frequent:
				cadence = "reachable from a frame callback"
			elif redraw.has(name):
				cadence = "reachable from a redraw callback"
			elif setup.has(name):
				cadence = "reachable from setup"
			result.append({
				"mod": mod_id, "file": path, "function": name, "line": int(block.line) + index,
				"category": category,
				"gpu_path": GPU_PATHS[category],
				"cadence": cadence,
				"requires_gameplay_review": guarded,
				"priority": (2 if frequent else 0 if setup.has(name) else 1) if not guarded else 0,
			})
	return result


func _trace(blocks: Dictionary, roots: Array[String], reachable: Dictionary, calls: RegEx) -> void:
	while not roots.is_empty():
		var name: String = roots.pop_back()
		if reachable.has(name):
			continue
		reachable[name] = true
		for call: RegExMatch in calls.search_all(blocks[name].body):
			var callee := call.get_string(1)
			if blocks.has(callee) and not reachable.has(callee):
				roots.append(callee)


func without_literals(source: String, literals: RegEx) -> String:
	var parts := PackedStringArray()
	var at := 0
	for match_: RegExMatch in literals.search_all(source):
		var end := match_.get_end()
		parts.append(source.substr(at, match_.get_start() - at))
		var fragment := source.substr(match_.get_start(), end - match_.get_start())
		var lines := fragment.split("\n")
		for index in lines.size():
			lines[index] = " ".repeat(lines[index].length())
		parts.append("\n".join(lines))
		at = end
	parts.append(source.substr(at))
	return "".join(parts)


func _category(statement: String) -> String:
	for symbol: String in [".set_instance_transform(", ".set_instance_transform_2d(",
			".set_instance_color(", ".set_instance_custom_data("]:
		if symbol in statement:
			return "per-instance rendering updates"
	if ".set_shader_parameter(" in statement or ".set_instance_shader_parameter(" in statement:
		return "per-object shader parameters"
	if ".set_pixel(" in statement or ".set_pixelv(" in statement:
		return "CPU pixel loop"
	if ".surface_add_vertex(" in statement or ".add_vertex(" in statement:
		return "CPU mesh construction"
	if _drawing.search(statement):
		return "CanvasItem draw loop"
	return ""
