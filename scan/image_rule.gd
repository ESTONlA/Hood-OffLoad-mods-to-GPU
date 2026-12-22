extends RefCounted

const RUNTIME := "res://mods/perf_probe/gpu/image_compute.gd"
const ID := "[A-Za-z_][A-Za-z_0-9]*"
const NUMBER := "[0-9]+\\.[0-9]+|[0-9]+"

var _functions := RegEx.create_from_string("(?m)^(?:static )?func ([A-Za-z_][A-Za-z_0-9]*)\\(")
var _tint := _pattern([
	"(?<body>(?<indent>\\t+)for (?<y>@) in (?<image>@)\\.get_height\\(\\):",
	"\\k<indent>\\tfor (?<x>@) in \\k<image>\\.get_width\\(\\):",
	"\\k<indent>\\t\\tvar (?<pixel>@) := \\k<image>\\.get_pixel\\(\\k<x>, \\k<y>\\)",
	"\\k<indent>\\t\\t\\k<image>\\.set_pixel\\(\\k<x>, \\k<y>, Color\\(\\k<pixel>\\.r \\* (?<tint>@)\\.r, \\k<pixel>\\.g \\* \\k<tint>\\.g, \\k<pixel>\\.b \\* \\k<tint>\\.b, \\k<pixel>\\.a\\)\\))",
])
var _remap := _pattern([
	"(?<indent>\\t+)var (?<w>@) := (?<image>@)\\.get_width\\(\\)",
	"\\k<indent>var (?<h>@) := \\k<image>\\.get_height\\(\\)",
	"(?<body>\\k<indent>for (?<y>@) in range\\(int\\(\\k<h> \\* (?<start_y>#)\\), \\k<h>\\):",
	"\\k<indent>\\tfor (?<x>@) in range\\(0, int\\(\\k<w> \\* (?<end_x>#)\\)\\):",
	"\\k<indent>\\t\\tvar (?<pixel>@) := \\k<image>\\.get_pixel\\(\\k<x>, \\k<y>\\)",
	"\\k<indent>\\t\\tvar (?<value>@) := \\(Vector3\\(\\k<pixel>\\.r, \\k<pixel>\\.g, \\k<pixel>\\.b\\) - (?<from>@)\\[0\\]\\) / \\k<from>\\[1\\] \\* (?<to>@)\\[1\\] \\+ \\k<to>\\[0\\]",
	"\\k<indent>\\t\\t\\k<image>\\.set_pixel\\(\\k<x>, \\k<y>, Color\\(clampf\\(\\k<value>\\.x, 0, 1\\), clampf\\(\\k<value>\\.y, 0, 1\\), clampf\\(\\k<value>\\.z, 0, 1\\), \\k<pixel>\\.a\\)\\))",
])
var _dot := _pattern([
	"(?<indent>\\t+)var (?<image>@) := Image\\.create(?:_empty)?\\((?<size>@), \\k<size>, false, Image\\.FORMAT_RGBA8\\)",
	"(?<body>\\k<indent>for (?<y>@) in \\k<size>:",
	"\\k<indent>\\tfor (?<x>@) in \\k<size>:",
	"\\k<indent>\\t\\tvar (?<distance>@) := Vector2\\(\\k<x> \\+ 0\\.5 - \\k<size> \\* 0\\.5, \\k<y> \\+ 0\\.5 - \\k<size> \\* 0\\.5\\)\\.length\\(\\) / \\(\\k<size> \\* 0\\.5\\)",
	"\\k<indent>\\t\\tvar (?<alpha>@) := clampf\\(1\\.0 - \\k<distance>, 0\\.0, 1\\.0\\)",
	"\\k<indent>\\t\\t\\k<alpha> = \\k<alpha> \\* \\k<alpha> \\* \\((?<boost>#) if \\k<distance> < (?<threshold>#) else 1\\.0\\)",
	"\\k<indent>\\t\\t\\k<image>\\.set_pixel\\(\\k<x>, \\k<y>, Color\\((?<color>#, #, #), clampf\\(\\k<alpha>, 0\\.0, 1\\.0\\)\\)\\))",
])
var _ellipse := _pattern([
	"(?<indent>\\t+)var (?<image>@) := Image\\.create(?:_empty)?\\((?<w>[0-9]+), (?<h>[0-9]+), false, Image\\.FORMAT_RGBA8\\)",
	"(?<body>\\k<indent>for (?<y>@) in \\k<h>:",
	"\\k<indent>\\tfor (?<x>@) in \\k<w>:",
	"\\k<indent>\\t\\tvar (?<dx>@) := \\(\\k<x> - (?<cx>#)\\) / (?<rx>#)",
	"\\k<indent>\\t\\tvar (?<dy>@) := \\(\\k<y> - (?<cy>#)\\) / (?<ry>#)",
	"(?:\\k<indent>\\t\\tvar (?<distance>@) := (?<hypot>sqrt\\(\\k<dx> \\* \\k<dx> \\+ \\k<dy> \\* \\k<dy>\\))\\r?\\n)?\\k<indent>\\t\\tvar (?<alpha>@) := clampf\\(1\\.0 - (?(distance)\\k<distance>|sqrt\\(\\k<dx> \\* \\k<dx> \\+ \\k<dy> \\* \\k<dy>\\)), 0\\.0, 1\\.0\\)",
	"(?:(?<edge>\\k<indent>\\t\\t\\k<alpha> = \\k<alpha> \\* \\k<alpha> \\* \\((?<base>#) \\+ (?<gain>#) \\* \\(1\\.0 - absf\\(\\k<dx>\\)\\)\\))\\r?\\n)?\\k<indent>\\t\\t\\k<image>\\.set_pixel\\(\\k<x>, \\k<y>, Color\\((?<color>#, #, #), (?(edge)\\k<alpha>|\\k<alpha> \\* \\k<alpha>)\\)\\))",
])
var _board := _pattern([
	"(?<indent>\\t+)var (?<image>@) := Image\\.create(?:_empty)?\\((?<size>@), \\k<size>, false, Image\\.FORMAT_RGBA8\\)",
	"\\k<indent>var (?<pixel>@) := (?<radius>@) \\* 2\\.0 / float\\(\\k<size>\\)",
	"(?<body>\\k<indent>for (?<y>@) in \\k<size>:",
	"\\k<indent>\\tfor (?<x>@) in \\k<size>:",
	"\\k<indent>\\t\\tvar (?<point>@) := Vector2\\(\\(float\\(\\k<x>\\) \\+ 0\\.5\\) / float\\(\\k<size>\\) \\* 2\\.0 - 1\\.0, 1\\.0 - \\(float\\(\\k<y>\\) \\+ 0\\.5\\) / float\\(\\k<size>\\) \\* 2\\.0\\) \\* \\k<radius>",
	"\\k<indent>\\t\\tvar (?<distance>@) := \\k<point>\\.length\\(\\)",
	"\\k<indent>\\t\\tif \\k<distance> > \\k<radius>:",
	"\\k<indent>\\t\\t\\t\\k<image>\\.set_pixel\\(\\k<x>, \\k<y>, Color\\(0, 0, 0, 0\\)\\)",
	"\\k<indent>\\t\\t\\tcontinue",
	"\\k<indent>\\t\\tvar (?<angle>@) := fposmod\\(rad_to_deg\\(atan2\\(\\k<point>\\.x, \\k<point>\\.y\\)\\) \\+ (?<offset>#), 360\\.0\\)",
	"\\k<indent>\\t\\tvar (?<even>@) := int\\(\\k<angle> / (?<sector>#)\\) % 2 == 0",
	"\\k<indent>\\t\\tvar (?<color>@) := (?<ink>@)",
	"\\k<indent>\\t\\tif \\k<distance> <= (?<bull>@):",
	"\\k<indent>\\t\\t\\t\\k<color> = (?<red>@)",
	"\\k<indent>\\t\\telif \\k<distance> <= (?<outer>@):",
	"\\k<indent>\\t\\t\\t\\k<color> = (?<green>@)",
	"\\k<indent>\\t\\telif \\k<distance> <= (?<double>@)\\.y:",
	"\\k<indent>\\t\\t\\tvar (?<ring>@) := \\(\\k<distance> >= (?<treble>@)\\.x and \\k<distance> <= \\k<treble>\\.y\\) or \\k<distance> >= \\k<double>\\.x",
	"\\k<indent>\\t\\t\\t\\k<color> = \\(\\k<red> if \\k<even> else \\k<green>\\) if \\k<ring> else \\(\\k<ink> if \\k<even> else (?<cream>@)\\)",
	"\\k<indent>\\t\\t\\tvar (?<edge>@) := fmod\\(\\k<angle>, (?<step>#)\\)",
	"\\k<indent>\\t\\t\\tif minf\\(\\k<edge>, (?<arc>#) - \\k<edge>\\) \\* deg_to_rad\\(1\\.0\\) \\* \\k<distance> < \\k<pixel> \\* (?<wire_size>#):",
	"\\k<indent>\\t\\t\\t\\t\\k<color> = (?<wire>@)",
	"\\k<indent>\\t\\tfor (?<boundary>@): float in \\[\\k<outer>, \\k<treble>\\.x, \\k<treble>\\.y, \\k<double>\\.x, \\k<double>\\.y\\]:",
	"\\k<indent>\\t\\t\\tif absf\\(\\k<distance> - \\k<boundary>\\) < \\k<pixel> \\* (?<ring_wire>#):",
	"\\k<indent>\\t\\t\\t\\t\\k<color> = \\k<wire>",
	"\\k<indent>\\t\\t\\k<image>\\.set_pixel\\(\\k<x>, \\k<y>, \\k<color>\\))",
])
var _icon := _pattern([
	"(?<indent>\\t+)(?<image>@)\\.convert\\(Image\\.FORMAT_RGBA8\\)",
	"\\k<indent>\\k<image>\\.resize\\((?<size>@), \\k<size>, Image\\.INTERPOLATE_BILINEAR\\)",
	"(?<body>\\k<indent>for (?<y>@) in \\k<size>:",
	"\\k<indent>\\tfor (?<x>@) in \\k<size>:",
	"\\k<indent>\\t\\tvar (?<pixel>@) := \\k<image>\\.get_pixel\\(\\k<x>, \\k<y>\\)",
	"\\k<indent>\\t\\tif \\k<pixel>\\.a < 0\\.5:",
	"\\k<indent>\\t\\t\\t\\k<image>\\.set_pixel\\(\\k<x>, \\k<y>, Color\\(0\\.0, 0\\.0, 0\\.0, 0\\.0\\)\\)",
	"\\k<indent>\\t\\t\\tcontinue",
	"\\k<indent>\\t\\t\\k<pixel>\\.a = 1\\.0",
	"\\k<indent>\\t\\tif (?<ammo>@):",
	"\\k<indent>\\t\\t\\t\\k<pixel> = Color\\.from_hsv\\(\\k<pixel>\\.h, minf\\(1\\.0, \\k<pixel>\\.s \\* (?<ammo_sat>@)\\), minf\\(1\\.0, \\k<pixel>\\.v \\* (?<ammo_value>@)\\)\\)",
	"\\k<indent>\\t\\telse:",
	"\\k<indent>\\t\\t\\t\\k<pixel> = Color\\.from_hsv\\(\\k<pixel>\\.h, \\k<pixel>\\.s \\* (?<gun_sat>@), (?<gun_floor>@) \\+ \\k<pixel>\\.v \\* (?<gun_range>@)\\)",
	"\\k<indent>\\t\\t\\k<image>\\.set_pixel\\(\\k<x>, \\k<y>, \\k<pixel>\\)",
	"\\k<indent>if \\k<ammo>:",
	"\\k<indent>\\tvar (?<copy>@) := \\k<image>\\.duplicate\\(\\) as Image",
	"\\k<indent>\\tfor \\k<y> in \\k<size>:",
	"\\k<indent>\\t\\tfor \\k<x> in \\k<size>:",
	"\\k<indent>\\t\\t\\tif \\k<copy>\\.get_pixel\\(\\k<x>, \\k<y>\\)\\.a > 0\\.5:",
	"\\k<indent>\\t\\t\\t\\tcontinue",
	"\\k<indent>\\t\\t\\tfor (?<offset>@): Vector2i in \\[Vector2i\\(1, 0\\), Vector2i\\(-1, 0\\), Vector2i\\(0, 1\\), Vector2i\\(0, -1\\)\\]:",
	"\\k<indent>\\t\\t\\t\\tvar (?<neighbor>@) := Vector2i\\(\\k<x>, \\k<y>\\) \\+ \\k<offset>",
	"\\k<indent>\\t\\t\\t\\tif \\k<neighbor>\\.x >= 0 and \\k<neighbor>\\.y >= 0 and \\k<neighbor>\\.x < \\k<size> and \\k<neighbor>\\.y < \\k<size> and \\k<copy>\\.get_pixelv\\(\\k<neighbor>\\)\\.a > 0\\.5:",
	"\\k<indent>\\t\\t\\t\\t\\t\\k<image>\\.set_pixel\\(\\k<x>, \\k<y>, Color\\(0\\.0, 0\\.0, 0\\.0, 1\\.0\\)\\)",
	"\\k<indent>\\t\\t\\t\\t\\tbreak)",
])


func recognize(source: String, clean: String, mod: Dictionary, file: String) -> Array[Dictionary]:
	var plans: Array[Dictionary] = []
	if not mod.get("canonical_mount", false) or file.get_extension() != "gd" or ".set_pixel(" not in clean:
		return plans
	for hit: RegExMatch in _tint.search_all(clean):
		_append(plans, source, clean, mod.id, file, hit, "RGBA8 image tint", "tint(%s, %s)" % [
			hit.get_string("image"), hit.get_string("tint"),
		])
	for hit: RegExMatch in _remap.search_all(clean):
		var from := hit.get_string("from")
		var target := hit.get_string("to")
		var start_y := "int(%s * %s)" % [hit.get_string("h"), hit.get_string("start_y")]
		_append(plans, source, clean, mod.id, file, hit, "RGBA8 regional color remap",
			"remap(%s, Rect2i(0, %s, int(%s * %s), %s - %s), %s[0], %s[1], %s[1], %s[0])" % [
				hit.get_string("image"), start_y, hit.get_string("w"), hit.get_string("end_x"),
				hit.get_string("h"), start_y, from, from, target, target,
			])
	for hit: RegExMatch in _dot.search_all(clean):
		_append(plans, source, clean, mod.id, file, hit, "procedural radial sprite", "radial(%s, Color(%s), %s, %s)" % [
			hit.get_string("image"), hit.get_string("color"), hit.get_string("threshold"), hit.get_string("boost"),
		])
	for hit: RegExMatch in _ellipse.search_all(clean):
		var w := hit.get_string("w").to_float()
		var h := hit.get_string("h").to_float()
		if hit.get_string("cx").to_float() != (w - 1.0) * 0.5 or hit.get_string("cy").to_float() != (h - 1.0) * 0.5 \
				or hit.get_string("rx").to_float() != w * 0.5 or hit.get_string("ry").to_float() != h * 0.5:
			continue
		var edge := "Vector2(1.0, 0.0)" if hit.get_string("edge").is_empty() \
			else "Vector2(%s, %s)" % [hit.get_string("base"), hit.get_string("gain")]
		_append(plans, source, clean, mod.id, file, hit, "procedural radial sprite", "radial(%s, Color(%s), 0.0, 1.0, %s)" % [
			hit.get_string("image"), hit.get_string("color"), edge,
		])
	for hit: RegExMatch in _board.search_all(clean):
		var sector := hit.get_string("sector")
		var wire_size := hit.get_string("wire_size")
		if sector != hit.get_string("step") or sector != hit.get_string("arc") or wire_size != hit.get_string("ring_wire"):
			continue
		var treble := hit.get_string("treble")
		var double_ring := hit.get_string("double")
		_append(plans, source, clean, mod.id, file, hit, "procedural sector and ring texture",
			"board(%s, Vector4(%s, %s, %s, %s), Vector4(%s.x, %s.y, %s.x, %s.y), Vector2(%s, %s), [%s, %s, %s, %s, %s])" % [
				hit.get_string("image"), hit.get_string("radius"), hit.get_string("bull"), hit.get_string("outer"), sector,
				treble, treble, double_ring, double_ring, wire_size, hit.get_string("offset"), hit.get_string("ink"),
				hit.get_string("cream"), hit.get_string("red"), hit.get_string("green"), hit.get_string("wire"),
			])
	for hit: RegExMatch in _icon.search_all(clean):
		_append(plans, source, clean, mod.id, file, hit, "RGBA8 icon styling and outline",
			"style_icon(%s, %s, Vector3(%s, %s, %s), Vector2(%s, %s))" % [
				hit.get_string("image"), hit.get_string("ammo"), hit.get_string("gun_sat"), hit.get_string("gun_floor"),
				hit.get_string("gun_range"), hit.get_string("ammo_sat"), hit.get_string("ammo_value"),
			])
	return plans


func _pattern(lines: PackedStringArray) -> RegEx:
	return RegEx.create_from_string("(?m)^" + "\\r?\\n".join(lines).replace("@", ID).replace("#", "(?:" + NUMBER + ")") + "(?=\\r?$)")


func _append(plans: Array[Dictionary], source: String, clean: String, mod_id: String, file: String,
		hit: RegExMatch, rule: String, call: String) -> void:
	var before := clean.left(hit.get_start())
	var functions := _functions.search_all(before)
	if functions.is_empty():
		return
	var indent := hit.get_string("indent")
	var original := source.substr(hit.get_start(), hit.get_end() - hit.get_start())
	var header := source.substr(hit.get_start(), hit.get_start("body") - hit.get_start())
	var body := original.substr(header.length())
	for line: String in clean.substr(hit.get_end()).split("\n"):
		if line.strip_edges().is_empty():
			continue
		if line.begins_with(indent + "\t"):
			return
		break
	var newline := "\r\n" if "\r\n" in original else "\n"
	var replacement := "%s%sif not preload(\"%s\").%s:%s\t%s" % [
		header, indent, RUNTIME, call, newline, body.replace(newline, newline + "\t"),
	]
	plans.append({"mod": mod_id, "file": file, "function": functions.back().get_string(1), "rule": rule,
		"line": before.count("\n") + 1, "revision": source.sha256_text().left(16),
		"script": "res://mods/%s/%s" % [mod_id, file], "find": original, "replace": replacement})
