extends RefCounted

const RAIN_PATH := "res://shaders/rain_streaks.gdshader"
const RAIN_SOURCE := "6a98f68a038ab9e1e1c72ce7a6a88cd86c8195400a15499c95cee1464f09ef7f"

static var _rain_shader: Shader


static func uniform_value(material: ShaderMaterial, key: StringName, value: Variant) -> void:
	if material.get_shader_parameter(key) != value:
		material.set_shader_parameter(key, value)


static func rain_material(node: MultiMeshInstance3D) -> ShaderMaterial:
	var source := node.material_override as ShaderMaterial
	if source == null or source.shader == null or DisplayServer.get_name() == "headless":
		return source
	var shader := source.shader
	if shader.resource_path != RAIN_PATH:
		return source
	var code := shader.code.replace("\r\n", "\n").strip_edges()
	if code.sha256_text() != RAIN_SOURCE:
		return source
	if _rain_shader == null:
		var candidate := Shader.new()
		candidate.code = _rain_code(code)
		if candidate.get_shader_uniform_list().is_empty():
			return source
		_rain_shader = candidate
	var result := ShaderMaterial.new()
	result.shader = _rain_shader
	result.render_priority = source.render_priority
	result.next_pass = source.next_pass
	for uniform: Dictionary in shader.get_shader_uniform_list():
		var key := StringName(uniform.name)
		var value: Variant = source.get_shader_parameter(key)
		if value != null:
			result.set_shader_parameter(key, value)
	node.material_override = result
	return result


static func _rain_code(code: String) -> String:
	var motion := code.find("\tfloat speed = ")
	var geometry := code.find("\tvec3 centre = ")
	var normal := code.find("\tNORMAL = ")
	var setup := code.substr(motion, geometry - motion).indent("\t")
	var visible := code.substr(geometry, normal - geometry)
	visible = visible.replace("\t// Hidden streaks collapse to a point.\n\tfloat shown = step(clearance, length(rel)) * step(seed.x, amount);\n", "")
	visible = visible.replace(" * shown;", ";").replace("\tVERTEX = ", "\train_vertex = ").indent("\t\t")
	return code.left(motion) + "\tvec3 rain_vertex = vec3(0.0, 0.0, -1.0);\n" \
		+ "\tif (seed.x <= amount) {\n" + setup \
		+ "\t\tif (length(rel) >= clearance) {\n" + visible + "\t\t}\n\t}\n" \
		+ "\tVERTEX = rain_vertex;\n" + code.substr(normal)
