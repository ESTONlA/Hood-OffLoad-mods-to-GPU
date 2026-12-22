extends RefCounted

const RUNTIME := "res://mods/perf_probe/gpu/panorama.gd"
const RULE := "procedural HDR panorama"
const ID := "[A-Za-z_][A-Za-z_0-9]*"
const FUNCTIONS := {"absf": "abs", "clampf": "clamp", "minf": "min", "maxf": "max", "lerpf": "mix",
	"sqrt": "sqrt", "sin": "sin", "cos": "cos"}

var _header := RegEx.create_from_string("(?m)^" + "\\r?\\n".join(PackedStringArray([
	"func (?<fn>@)\\(\\) -> Texture2D:",
	"\\tvar (?<width>@) := (?<w>[0-9]+)",
	"\\tvar (?<height>@) := (?<h>[0-9]+)",
	"\\tvar (?<image>@) := Image\\.create_empty\\(\\k<width>, \\k<height>, false, Image\\.FORMAT_RGBF\\)",
	"\\tfor (?<y>@) in \\k<height>:",
	"\\t\\tvar (?<v>@) := float\\(\\k<y>\\) / float\\(\\k<height> - 1\\)",
	"\\t\\tfor (?<x>@) in \\k<width>:",
	"\\t\\t\\tvar (?<u>@) := float\\(\\k<x>\\) / float\\(\\k<width>\\)",
])).replace("@", ID) + "(?=\\r?$)")
var _consumer := RegEx.create_from_string("(?m)^" + "\\r?\\n".join(PackedStringArray([
	"\\tvar (?<material>@) := PanoramaSkyMaterial\\.new\\(\\)",
	"\\t\\k<material>\\.panorama = (?<fn>@)\\(\\)",
	"\\t(?<sky>@)\\.sky_material = \\k<material>",
])).replace("@", ID) + "(?=\\r?$)")
var _statement := RegEx.create_from_string("^(?:(?<declare>var %s) := |(?<assign>%s) (?<op>[+*-]?=) |(?<branch>if) )(?<expr>.+)$" % [ID, ID])
var _token := RegEx.create_from_string("[\\t ]+|[0-9]+\\.[0-9]+|%s|==|!=|<=|>=|[()+*/<>,\\-]" % ID)
var _functions := RegEx.create_from_string("(?m)^func [A-Za-z_][A-Za-z_0-9]*\\(")


func recognize(source: String, clean: String, mod: Dictionary, file: String) -> Dictionary:
	if not mod.get("canonical_mount", false) or file.get_extension() != "gd" or "perf_probe_panorama_material" in clean:
		return {}
	var producers := _header.search_all(clean)
	var consumers := _consumer.search_all(clean)
	if producers.size() != 1 or consumers.size() != 1:
		return {}
	var producer: RegExMatch = producers[0]
	var consumer: RegExMatch = consumers[0]
	if producer.get_string("fn") != consumer.get_string("fn"):
		return {}
	var calls := RegEx.create_from_string("\\b%s\\s*\\(" % producer.get_string("fn"))
	if calls.search_all(clean).size() != 2 or not _local_material(clean, consumer):
		return {}
	var width := producer.get_string("w").to_int()
	var height := producer.get_string("h").to_int()
	if width < 16 or height < 16 or width > 1024 or height > 512:
		return {}
	var end := _functions.search(clean, producer.get_end())
	var body := clean.substr(producer.get_end(), (end.get_start() if end else clean.length()) - producer.get_end())
	var lines := _translate(body, producer, width, height)
	if lines.is_empty():
		return {}
	var exact := source.substr(consumer.get_start(), consumer.get_end() - consumer.get_start())
	var newline := "\r\n" if "\r\n" in exact else "\n"
	var replacement := newline.join(PackedStringArray([
		"\tvar perf_probe_panorama_material := preload(\"%s\").create(self, %s, Vector2(%d, %d), %s)" % [
			RUNTIME, JSON.stringify(mod.version), width, height, JSON.stringify(lines),
		],
		"\tif perf_probe_panorama_material != null:",
		"\t\t%s.sky_material = perf_probe_panorama_material" % consumer.get_string("sky"),
		"\telse:",
		"\t" + exact.replace(newline, newline + "\t"),
	]))
	return {"mod": mod.id, "file": file, "function": producer.get_string("fn"), "rule": RULE,
		"line": clean.left(producer.get_start()).count("\n") + 1, "revision": source.sha256_text().left(16),
		"script": "res://mods/%s/%s" % [mod.id, file], "find": exact, "replace": replacement}


func _local_material(clean: String, consumer: RegExMatch) -> bool:
	var name := consumer.get_string("material")
	var sky := consumer.get_string("sky")
	var setup := RegEx.create_from_string("(?m)^\\t(?<environment>%s)\\.background_mode = Environment\\.BG_(?:CLEAR_COLOR|COLOR)\\r?\\n\\tvar %s := Sky\\.new\\(\\)\\r?\\n$" % [ID, sky])
	var before := setup.search(clean.left(consumer.get_start()))
	if before == null or before.get_end() != consumer.get_start():
		return false
	var end := _functions.search(clean, consumer.get_end())
	var after := clean.substr(consumer.get_end(), (end.get_start() if end else clean.length()) - consumer.get_end())
	return after.strip_edges().get_slice("\n", 0).strip_edges() == "%s.sky = %s" % [before.get_string("environment"), sky] \
		and RegEx.create_from_string("\\b%s\\b" % name).search(after) == null


func _translate(body: String, producer: RegExMatch, width: int, height: int) -> String:
	var names := {producer.get_string("u"): "pp_u", producer.get_string("v"): "pp_v"}
	if names.size() != 2:
		return ""
	var shader := PackedStringArray([
		"float pp_u = pp_pixel.x / %d.0;" % width,
		"float pp_v = pp_pixel.y / %d.0;" % (height - 1),
	])
	var image := producer.get_string("image")
	var pixel := RegEx.create_from_string("^%s\\.set_pixel\\(%s, %s, Color\\((.*)\\)\\)$" % [
		image, producer.get_string("x"), producer.get_string("y"),
	])
	var expected_return := "return ImageTexture.create_from_image(%s)" % image
	var depth := 0
	var needs_body := false
	var found_pixel := false
	for line: String in body.split("\n"):
		var statement := line.strip_edges()
		if statement.is_empty():
			continue
		if found_pixel:
			return "\n".join(shader) if line.begins_with("\t") and statement == expected_return \
				and body.strip_edges(false, true).ends_with("\n\t" + expected_return) else ""
		var indent := line.length() - line.strip_edges(true, false).length() - 3
		if indent < 0 or indent > 3 or not line.begins_with("\t".repeat(indent + 3)) \
				or indent > depth or (needs_body and indent != depth) or shader.size() > 40:
			return ""
		while depth > indent:
			shader.append("}")
			depth -= 1
		needs_body = false
		var output := pixel.search(statement)
		if output != null:
			if indent != 0:
				return ""
			var value := _expression(output.get_string(1), names)
			if value.is_empty():
				return ""
			shader.append("return vec3(%s);" % value)
			found_pixel = true
			continue
		var match_ := _statement.search(statement)
		if match_ == null:
			return ""
		var expression := match_.get_string("expr")
		if match_.get_string("branch") == "if":
			if not expression.ends_with(":"):
				return ""
			var condition := _expression(expression.trim_suffix(":"), names, true)
			if condition.is_empty():
				return ""
			shader.append("if (%s) {" % condition)
			depth += 1
			needs_body = true
		else:
			var value := _expression(expression, names)
			if value.is_empty():
				return ""
			var declared := match_.get_string("declare").trim_prefix("var ")
			var assigned := match_.get_string("assign")
			if not declared.is_empty() and indent == 0 and not names.has(declared):
				names[declared] = "pp_l%d" % names.size()
				shader.append("float %s = %s;" % [names[declared], value])
			elif names.has(assigned) and names[assigned] not in ["pp_u", "pp_v"]:
				shader.append("%s %s %s;" % [names[assigned], match_.get_string("op"), value])
			else:
				return ""
	return ""


func _expression(source: String, names: Dictionary, condition := false) -> String:
	if source.length() > 180:
		return ""
	var translated := PackedStringArray()
	var at := 0
	for token: RegExMatch in _token.search_all(source):
		if token.get_start() != at:
			return ""
		at = token.get_end()
		var word := token.get_string()
		if names.has(word):
			translated.append(names[word])
		elif FUNCTIONS.has(word):
			translated.append(FUNCTIONS[word])
		elif word in ["and", "or", "<", ">", "==", "!=", "<=", ">="]:
			if not condition:
				return ""
			translated.append("&&" if word == "and" else ("||" if word == "or" else word))
		elif word.strip_edges().is_empty() or word in ["(", ")", "+", "-", "*", "/", ","] or word.is_valid_float():
			translated.append(word)
		else:
			return ""
	return "".join(translated) if at == source.length() else ""
