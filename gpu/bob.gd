extends RefCounted

const SHADER := preload("sine_bob.gdshader")
const STATE := &"perf_probe_gpu_bob"


static func apply(owner: MultiMeshInstance3D, rest: Array, elapsed: float,
		speed: float, phase_step: float, amplitude: float, version: String) -> bool:
	var mesh := owner.multimesh
	var state: Dictionary = owner.get_meta(STATE) if owner.has_meta(STATE) else {}
	if mesh == null or mesh.mesh == null or mesh.instance_count != rest.size() \
			or mesh.transform_format != MultiMesh.TRANSFORM_3D or absf(elapsed) > 3600.0 \
			or not is_finite(elapsed):
		_release(owner, state)
		return false
	if not state.is_empty() and (state.mesh != mesh or state.geometry != mesh.mesh \
			or not is_same(state.rest, rest) or owner.material_override != state.material):
		_release(owner, state)
		return false
	if state.is_empty():
		if DisplayServer.get_name() == "headless" or owner.material_override != null \
				or mesh.use_colors or mesh.use_custom_data or not _matches_version(owner, version):
			return false
		for surface in mesh.mesh.get_surface_count():
			if mesh.mesh.surface_get_material(surface) != null:
				return false
		for value: Variant in rest:
			if not value is Transform3D or not value.is_finite() \
					or not value.basis.is_equal_approx(Basis.IDENTITY):
				return false
		for index in rest.size():
			mesh.set_instance_transform(index, rest[index])
		var material := ShaderMaterial.new()
		material.shader = SHADER
		material.set_shader_parameter(&"speed", speed)
		material.set_shader_parameter(&"phase_step", phase_step)
		material.set_shader_parameter(&"amplitude", amplitude)
		state = {"mesh": mesh, "geometry": mesh.mesh, "rest": rest,
			"material": material, "margin": owner.extra_cull_margin}
		owner.set_meta(STATE, state)
		owner.extra_cull_margin = maxf(owner.extra_cull_margin, absf(amplitude))
		owner.material_override = material
	var material := state.material as ShaderMaterial
	material.set_shader_parameter(&"elapsed", elapsed)
	return true


static func _matches_version(owner: MultiMeshInstance3D, version: String) -> bool:
	var loader := HoodMods.loader()
	if loader == null:
		return false
	var script := owner.get_script() as Script
	if script == null:
		return false
	var mod: Dictionary = loader.call(&"mod", script.resource_path.get_slice("/", 3))
	return String(mod.get("loaded_version", "")) == version


static func _release(owner: MultiMeshInstance3D, state: Dictionary) -> void:
	if state.is_empty():
		return
	if owner.material_override == state.material:
		owner.material_override = null
	owner.extra_cull_margin = state.margin
	owner.remove_meta(STATE)
