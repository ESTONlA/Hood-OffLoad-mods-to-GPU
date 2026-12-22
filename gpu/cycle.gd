extends RefCounted

const ModVersion = preload("mod_version.gd")
const STATE := &"perf_probe_gpu_cycle"


static func apply(owner: Node, rows: Array, shader: Shader, timing: Vector3, settings: Dictionary) -> bool:
	var state: Dictionary = owner.get_meta(STATE) if owner.has_meta(STATE) else {}
	if rows.is_empty() or shader == null:
		release(owner)
		return false
	if not state.is_empty() and (state.shader != shader or not is_same(state.rows, rows) \
			or state.count != rows.size() or not is_same(state.first_row, rows.front()) \
			or not is_same(state.last_row, rows.back())):
		release(owner)
		state = {}
	var period := 2.0 * (timing.x + timing.y + timing.z)
	var clock := fposmod(Time.get_unix_time_from_system(), period)
	if state.is_empty():
		if DisplayServer.get_name() == "headless" or not ModVersion.matches(owner, settings.version):
			return false
		state = _prepare(owner, rows, shader, timing, clock, settings)
		if state.is_empty():
			return false
		owner.set_meta(STATE, state)
		var cleanup := release.bind(owner)
		if not owner.tree_exiting.is_connected(cleanup):
			owner.tree_exiting.connect(cleanup)
		shader.changed.connect(cleanup, CONNECT_ONE_SHOT)
	else:
		RenderingServer.global_shader_parameter_set(state.uniform, clock)
		state.clock = clock
	return true


static func _prepare(owner: Node, rows: Array, shader: Shader, timing: Vector3, clock: float, settings: Dictionary) -> Dictionary:
	var original := shader.code
	if original.replace("\r\n", "\n").strip_edges().sha256_text() != settings.shader_sha:
		return {}
	var period := 2.0 * (timing.x + timing.y + timing.z)
	var bindings := {}
	for row: Variant in rows:
		if not row is Dictionary:
			return {}
		var material: Variant = row.get(settings.material)
		var offset: Variant = row.get(settings.offset)
		if not material is ShaderMaterial or material.shader != shader \
				or not row.get(settings.cache) is Vector2i or (not offset is float and not offset is int) \
				or not is_finite(float(offset)) or bindings.has(material):
			return {}
		bindings[material] = {"row": row, "offset": fposmod(float(offset), period)}
	var uniform := StringName("pp_cycle_clock_%d" % owner.get_instance_id())
	var rewrite := original.replace(settings.shader_find, settings.shader_replace)
	rewrite = rewrite.replace("void fragment() {", _shader_code(uniform, timing) + "\nvoid fragment() {")
	RenderingServer.global_shader_parameter_add(uniform, RenderingServer.GLOBAL_VAR_TYPE_FLOAT, clock)
	shader.code = rewrite
	for material: ShaderMaterial in bindings:
		material.set_shader_parameter(&"pp_cycle_offset", bindings[material].offset)
	return {
		"shader": shader, "original": original, "rewrite": rewrite, "uniform": uniform,
		"bindings": bindings, "clock": clock, "timing": timing, "settings": settings,
		"rows": rows, "count": rows.size(), "first_row": rows.front(), "last_row": rows.back(),
	}


static func release(owner: Node) -> void:
	if not owner.has_meta(STATE):
		return
	var state: Dictionary = owner.get_meta(STATE)
	var shader: Shader = state.shader
	var cleanup := release.bind(owner)
	if shader.changed.is_connected(cleanup):
		shader.changed.disconnect(cleanup)
	if shader.code == state.rewrite:
		shader.code = state.original
		_restore_phases(state)
	RenderingServer.global_shader_parameter_remove(state.uniform)
	owner.remove_meta(STATE)


static func _restore_phases(state: Dictionary) -> void:
	var timing: Vector3 = state.timing
	var half := timing.x + timing.y + timing.z
	var settings: Dictionary = state.settings
	for material: ShaderMaterial in state.bindings:
		if material.shader != state.shader:
			continue
		var binding: Dictionary = state.bindings[material]
		var clock: float = state.clock + binding.offset
		var first := _phase(fposmod(clock, 2.0 * half), timing)
		var second := _phase(fposmod(clock - half, 2.0 * half), timing)
		material.set_shader_parameter(settings.first, first)
		material.set_shader_parameter(settings.second, second)
		binding.row[settings.cache] = Vector2i(first, second)


static func _phase(phase: float, timing: Vector3) -> int:
	if phase < timing.x:
		return 0
	if phase < timing.x + timing.y:
		return 1
	return 2


static func _shader_code(uniform: StringName, timing: Vector3) -> String:
	var half := timing.x + timing.y + timing.z
	return """
global uniform float %s;
uniform float pp_cycle_offset = 0.0;
varying flat ivec2 pp_cycle_phases;

int pp_cycle_phase(float phase) {
	if (phase < %.6f) {
		return 0;
	}
	if (phase < %.6f) {
		return 1;
	}
	return 2;
}

void vertex() {
	float t = %s + pp_cycle_offset;
	pp_cycle_phases = ivec2(pp_cycle_phase(mod(t, %.6f)), pp_cycle_phase(mod(t - %.6f, %.6f)));
}
""" % [uniform, timing.x, timing.x + timing.y, uniform, 2.0 * half, half, 2.0 * half]
