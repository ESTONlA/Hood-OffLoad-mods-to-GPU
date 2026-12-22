extends RefCounted

const RUNTIME := "res://mods/perf_probe/gpu/cycle.gd"
const RULE := "staggered two-direction shader cycle"
const IDENTIFIER := "[A-Za-z_][A-Za-z_0-9]*"

var _writer := _pattern([
	"func (?<fn>@)\\(\\) -> void:",
	"\\tfor (?<row>@): Dictionary in (?<rows>@):",
	"\\t\\tvar (?<pair>@) := Vector2i\\((?<phase>@)\\(\\k<row>, Vector3\\.FORWARD\\), \\k<phase>\\(\\k<row>, Vector3\\.RIGHT\\)\\)",
	"\\t\\tif \\k<pair> == \\k<row>\\[\"(?<cache>@)\"\\]:",
	"\\t\\t\\tcontinue",
	"\\t\\t\\k<row>\\[\"\\k<cache>\"\\] = \\k<pair>",
	"\\t\\tvar (?<material>@) := \\k<row>\\[\"(?<material_key>@)\"\\] as ShaderMaterial",
	"\\t\\t\\k<material>\\.set_shader_parameter\\(&\"(?<first>@)\", \\k<pair>\\.x\\)",
	"\\t\\t\\k<material>\\.set_shader_parameter\\(&\"(?<second>@)\", \\k<pair>\\.y\\)",
])
var _phase := _pattern([
	"func (?<fn>@)\\((?<row>@): Dictionary, (?<direction>@): Vector3\\) -> int:",
	"\\tvar (?<time>@) := fposmod\\(Time\\.get_unix_time_from_system\\(\\) \\+ float\\(\\k<row>\\[\"(?<offset>@)\"\\]\\), (?<cycle>@)\\)",
	"\\tvar (?<half>@) := (?<green>@) \\+ (?<yellow>@) \\+ (?<gap>@)",
	"\\tif absf\\(\\k<direction>\\.x\\) > absf\\(\\k<direction>\\.z\\):",
	"\\t\\t\\k<time> = fposmod\\(\\k<time> - \\k<half>, \\k<cycle>\\)",
	"\\tif \\k<time> < \\k<green>:",
	"\\t\\treturn (?<go>@)",
	"\\tif \\k<time> < \\k<green> \\+ \\k<yellow>:",
	"\\t\\treturn (?<wait>@)",
	"\\treturn (?<stop>@)",
])
var _schedule := _pattern([
	"\\tif not is_instance_valid\\((?<owner>@)\\):",
	"\\t\\t(?<timer>@) -= (?<delta>@)",
	"\\t\\tif \\k<timer> <= 0\\.0:",
	"\\t\\t\\t\\k<timer> = [0-9]+\\.[0-9]+",
	"\\t\\t\\t(?<call>@)\\(\\)",
])
var _shader_setup := RegEx.create_from_string("(?m)^\\t(?<shader>%s)\\.code = (?<value>%s)\\r?$" % [IDENTIFIER, IDENTIFIER])


func recognize(source: String, clean: String, mod: Dictionary, file: String) -> Dictionary:
	if not mod.running or not mod.get("canonical_mount", false) or file.get_extension() != "gd":
		return {}
	var writer := _find_block(_writer, source, clean)
	var phase := _find_block(_phase, source, clean)
	var schedule := _find_block(_schedule, source, clean)
	if writer == null or phase == null or schedule == null:
		return {}
	if writer.get_string("phase") != phase.get_string("fn") or writer.get_string("fn") != schedule.get_string("call"):
		return {}
	var process := RegEx.create_from_string("(?m)^func _process\\(%s: float\\) -> void:\\r?$" % schedule.get_string("delta")).search(clean)
	if process == null or process.get_end() >= schedule.get_start() \
			or "\nfunc " in clean.substr(process.get_end(), schedule.get_start() - process.get_end()):
		return {}
	var rows := writer.get_string("rows")
	var shader := _find_shader(source, clean, rows, writer.get_string("first"), writer.get_string("second"))
	var timing := _timing(phase, clean)
	if shader.is_empty() or timing.is_empty():
		return {}
	var method := writer.get_string("fn")
	var uses := RegEx.create_from_string("\\b%s\\s*\\(" % method).search_all(clean)
	if uses.size() != 2:
		return {}
	var exact := schedule.get_string()
	var newline := "\r\n" if "\r\n" in exact else "\n"
	var settings := {
		"offset": phase.get_string("offset"), "material": writer.get_string("material_key"),
		"cache": writer.get_string("cache"), "first": writer.get_string("first"),
		"second": writer.get_string("second"), "shader_sha": shader.signature,
		"shader_find": shader.find, "shader_replace": shader.replace, "version": str(mod.version),
	}
	var args := "%s, %s, %s, %s" % [rows, shader.field, timing, JSON.stringify(settings)]
	var setup := 'preload("%s")' % RUNTIME
	var last_line := exact.rfind(newline)
	var replacement := exact.left(last_line) + newline + "\t\t\tif not %s.apply(self, %s):" % [setup, args]
	replacement += newline + "\t\t\t\t" + method + "()"
	replacement += newline + "\telse:" + newline + "\t\t%s.release(self)" % setup
	return {
		"mod": mod.id, "file": file, "function": method, "rule": RULE,
		"line": clean.left(writer.get_start()).count("\n") + 1,
		"revision": source.sha256_text().left(16), "script": "res://mods/%s/%s" % [mod.id, file],
		"find": exact, "replace": replacement,
	}


func _pattern(lines: PackedStringArray) -> RegEx:
	return RegEx.create_from_string("(?m)^" + "\\r?\\n".join(lines).replace("@", IDENTIFIER) + "(?=\\r?$)")


func _find_block(regex: RegEx, source: String, clean: String) -> RegExMatch:
	var matches := regex.search_all(source)
	if matches.size() != 1:
		return null
	var match_: RegExMatch = matches[0]
	if clean.substr(match_.get_start(), 1) != source.substr(match_.get_start(), 1):
		return null
	var rest := clean.substr(match_.get_end()).split("\n")
	var indent := 1 if match_.get_string().begins_with("\t") else 0
	for line: String in rest:
		if not line.strip_edges().is_empty():
			var content := line.strip_edges(true, false)
			if line.length() - content.length() > indent or content.begins_with("else:") or content.begins_with("elif "):
				return null
			break
	return match_


func _find_shader(source: String, clean: String, rows: String, first: String, second: String) -> Dictionary:
	if first == second:
		return {}
	for binding: RegExMatch in _shader_setup.search_all(clean):
		var field := binding.get_string("shader")
		var initializer := RegEx.create_from_string("(?m)^\\t%s = Shader\\.new\\(\\)\\r?$" % field)
		var builder := RegEx.create_from_string("(?m)^\\t+%s\\.assign\\(%s\\.%s\\([^\\r\\n]*\\b%s\\b[^\\r\\n]*\\)\\)\\r?$" % [rows, IDENTIFIER, IDENTIFIER, field])
		if initializer.search(clean) == null or builder.search(clean) == null:
			continue
		var declaration := RegEx.create_from_string('(?ms)^const %s := """(.*?)"""' % binding.get_string("value"))
		var literal := declaration.search(source)
		if literal == null or not clean.substr(literal.get_start(), 6).begins_with("const"):
			continue
		var shader := literal.get_string(1).replace("\r\n", "\n").strip_edges()
		var vertex := RegEx.create_from_string("\\bvoid\\s+vertex\\s*\\(")
		if not shader.begins_with("shader_type spatial;") or vertex.search(shader) != null \
				or "pp_cycle_" in shader or shader.count("void fragment() {") != 1:
			continue
		if shader.count("uniform int %s = 0;" % first) != 1 or shader.count("uniform int %s = 0;" % second) != 1:
			continue
		var selector := RegEx.create_from_string("int (?<state>%s) = abs\\((?<normal>%s)\\.z\\) >= abs\\(\\k<normal>\\.x\\) \\? %s : %s;" % [IDENTIFIER, IDENTIFIER, first, second])
		var direction := selector.search_all(shader)
		var original_states := RegEx.create_from_string("\\b(?:%s|%s)\\b" % [first, second])
		if direction.size() != 1 or original_states.search_all(shader).size() != 4:
			continue
		var match_: RegExMatch = direction[0]
		var replacement := "int %s = abs(%s.z) >= abs(%s.x) ? pp_cycle_phases.x : pp_cycle_phases.y;" % [
			match_.get_string("state"), match_.get_string("normal"), match_.get_string("normal"),
		]
		return {"field": field, "signature": shader.sha256_text(), "find": match_.get_string(), "replace": replacement}
	return {}


func _timing(phase: RegExMatch, clean: String) -> String:
	var green := phase.get_string("green")
	var yellow := phase.get_string("yellow")
	var gap := phase.get_string("gap")
	var expression := "const %s := 2.0 * (%s + %s + %s)" % [phase.get_string("cycle"), green, yellow, gap]
	var expression_pattern := RegEx.create_from_string("(?m)^" + expression.replace(".", "\\.").replace("*", "\\*").replace("(", "\\(").replace(")", "\\)").replace("+", "\\+") + "[\\t ]*\\r?$")
	if expression_pattern.search(clean) == null:
		return ""
	var states := RegEx.create_from_string("(?m)^enum \\{ %s, %s, %s \\}[\\t ]*\\r?$" % [
		phase.get_string("go"), phase.get_string("wait"), phase.get_string("stop"),
	])
	if states.search(clean) == null:
		return ""
	var values := PackedStringArray()
	for name: String in [green, yellow, gap]:
		var declaration := RegEx.create_from_string("(?m)^const %s := ([0-9]+\\.[0-9]+)[\\t ]*\\r?$" % name).search(clean)
		if declaration == null:
			return ""
		var seconds := float(declaration.get_string(1))
		if seconds < 0.1 or seconds > 120.0:
			return ""
		values.append(declaration.get_string(1))
	return "Vector3(%s)" % ", ".join(values)
