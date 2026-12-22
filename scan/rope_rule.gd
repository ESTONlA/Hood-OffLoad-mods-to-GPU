extends RefCounted

const RUNTIME := "res://mods/perf_probe/gpu/rope.gd"
const RULE := "parabolic tube vertex deformation"
const IDENTIFIER := "[A-Za-z_][A-Za-z_0-9]*"

var _geometry := RegEx.create_from_string("(?m)^" + "\\r?\\n".join(PackedStringArray([
	"\\tvar (?<points>@) (?::=|=) PackedVector3Array\\(\\)",
	"\\tfor (?<sample>@) in (?<segments>@) \\+ 1:",
	"\\t\\tvar (?<t>@) (?::=|=) float\\(\\k<sample>\\) / \\k<segments>",
	"\\t\\t\\k<points>\\.append\\((?<start>@)\\.lerp\\((?<end>@), \\k<t>\\) \\+ Vector3\\.DOWN \\* (?<sag>@) \\* 4\\.0 \\* \\k<t> \\* \\(1\\.0 - \\k<t>\\)\\)",
	"\\t(?<node>@)\\.visible = true",
	"\\t\\k<node>\\.global_transform = Transform3D\\.IDENTITY",
	"\\t(?<mesh>@)\\.clear_surfaces\\(\\)",
	"\\t\\k<mesh>\\.surface_begin\\(Mesh\\.PRIMITIVE_TRIANGLES\\)",
	"\\tvar (?<span>@) (?::=|=) \\(\\k<end> - \\k<start>\\)\\.normalized\\(\\)",
	"\\tvar (?<side>@) (?::=|=) \\k<span>\\.cross\\(Vector3\\.UP if absf\\(\\k<span>\\.y\\) < 0\\.98 else Vector3\\.RIGHT\\)\\.normalized\\(\\)",
	"\\tfor (?<ring>@) in \\k<segments>:",
	"\\t\\tvar (?<a>@) (?::=|=) \\k<points>\\[\\k<ring>\\]",
	"\\t\\tvar (?<b>@) (?::=|=) \\k<points>\\[\\k<ring> \\+ 1\\]",
	"\\t\\tvar (?<along>@) (?::=|=) \\(\\k<b> - \\k<a>\\)\\.normalized\\(\\)",
	"\\t\\tvar (?<normal>@) (?::=|=) \\k<along>\\.cross\\(\\k<side>\\.cross\\(\\k<along>\\)\\)\\.normalized\\(\\)",
	"\\t\\tfor (?<k>@) in (?<sides>@):",
	"\\t\\t\\tvar (?<na>@) (?::=|=) \\k<normal>\\.rotated\\(\\k<along>, TAU \\* \\k<k> / \\k<sides>\\)",
	"\\t\\t\\tvar (?<nb>@) (?::=|=) \\k<normal>\\.rotated\\(\\k<along>, TAU \\* \\(\\k<k> \\+ 1\\) / \\k<sides>\\)",
	"\\t\\t\\tfor (?<v>@): Array in \\[\\[\\k<a>, \\k<na>\\], \\[\\k<b>, \\k<na>\\], \\[\\k<b>, \\k<nb>\\], \\[\\k<a>, \\k<na>\\], \\[\\k<b>, \\k<nb>\\], \\[\\k<a>, \\k<nb>\\]\\]:",
	"\\t\\t\\t\\t\\k<mesh>\\.surface_set_normal\\(\\k<v>\\[1\\]\\)",
	"\\t\\t\\t\\t\\k<mesh>\\.surface_add_vertex\\(\\k<v>\\[0\\] \\+ \\k<v>\\[1\\] \\* (?<radius>@)\\)",
	"\\t\\k<mesh>\\.surface_end\\(\\)(?=\\r?$)",
])).replace("@", IDENTIFIER))
var _functions := RegEx.create_from_string("(?m)^func (%s)\\(" % IDENTIFIER)
var _extends := RegEx.create_from_string("(?m)^extends[\\t ]+\\S")


func recognize(source: String, clean: String, mod: Dictionary, file: String) -> Dictionary:
	if not mod.get("canonical_mount", false) or file.get_extension() != "gd":
		return {}
	var hits := _geometry.search_all(clean)
	if hits.size() != 1:
		return {}
	var hit: RegExMatch = hits[0]
	var mesh := hit.get_string("mesh")
	var node := hit.get_string("node")
	var before := clean.left(hit.get_start())
	if "%s = ImmediateMesh.new()" % mesh not in before or "%s.mesh = %s" % [node, mesh] not in before:
		return {}
	var tail := clean.substr(hit.get_end())
	var next := tail.strip_edges(false, true).split("\n")
	for line: String in next:
		if not line.strip_edges().is_empty():
			if line.begins_with("\t") or line.begins_with(" "):
				return {}
			break
	var other_uses := RegEx.create_from_string("\\b%s\\b" % mesh)
	if other_uses.search_all(before + tail).size() != 3:
		return {}
	var functions := _functions.search_all(before)
	if functions.is_empty():
		return {}
	var segments := _constant(clean, hit.get_string("segments"), "[0-9]+")
	var sides := _constant(clean, hit.get_string("sides"), "[0-9]+")
	var radius := _constant(clean, hit.get_string("radius"), "[0-9]+\\.[0-9]+")
	if int(segments) < 2 or int(segments) > 64 or int(sides) < 3 or int(sides) > 16 \
			or float(radius) < 0.001 or float(radius) > 0.5:
		return {}
	var exact := source.substr(hit.get_start(), hit.get_end() - hit.get_start())
	var newline := "\r\n" if "\r\n" in exact else "\n"
	var args := "%s, %s, %s, %s, %s, Vector3(%s, %s, %s), %s, %s" % [
		node, mesh, hit.get_string("start"), hit.get_string("end"), hit.get_string("sag"),
		segments, sides, radius, JSON.stringify(mod.id), JSON.stringify(mod.version),
	]
	var guard := newline.join(PackedStringArray([
		"\tif preload(\"%s\").apply(%s):" % [RUNTIME, args],
		"\t\t%s.visible = true" % node,
		"\t\t%s.global_transform = Transform3D.IDENTITY" % node,
		"\t\treturn",
		"",
	]))
	var target := "res://mods/%s/%s" % [mod.id, file] if _extends.search(clean) != null else ""
	return {
		"mod": mod.id, "file": file, "function": functions.back().get_string(1), "rule": RULE,
		"line": before.count("\n") + 1, "revision": source.sha256_text().left(16),
		"script": target, "find": exact, "replace": guard + exact,
	}


func _constant(clean: String, name: String, value: String) -> String:
	var regex := RegEx.create_from_string("(?m)^const %s := (%s)[\\t ]*\\r?$" % [name, value])
	var hit := regex.search(clean)
	return hit.get_string(1) if hit != null else ""
