extends RefCounted

const SHADER := preload("parabolic_tube.gdshader")
const ModVersion = preload("mod_version.gd")
const STATE := &"perf_probe_gpu_rope"


static func apply(node: MeshInstance3D, original_mesh: ImmediateMesh, first: Vector3,
		last: Vector3, sag: float, dimensions: Vector3, mod_id: String, version: String) -> bool:
	if not is_instance_valid(node) or original_mesh == null:
		return false
	var state: Dictionary = node.get_meta(STATE) if node.has_meta(STATE) else {}
	var span := last - first
	if not first.is_finite() or not last.is_finite() or not is_finite(sag) or sag < 0.0 or sag > 64.0 \
			or span.length_squared() < 0.0001 or span.length_squared() > 262144.0 \
			or (sag > 0.0 and Vector2(span.x, span.z).length_squared() < 0.0001):
		_release(node, state)
		return false
	if not state.is_empty() and (node.mesh != state.mesh or node.material_override != state.material \
			or node.material_overlay != null or original_mesh != state.original_mesh):
		_release(node, state)
		return false
	if state.is_empty():
		if DisplayServer.get_name() == "headless" or node.mesh != original_mesh or node.material_overlay != null \
				or not ModVersion.matches_id(mod_id, version):
			return false
		var source := node.material_override as StandardMaterial3D
		if not _supports(source):
			return false
		var mesh := _build(int(dimensions.x), int(dimensions.y))
		if mesh == null:
			return false
		var material := ShaderMaterial.new()
		material.shader = SHADER
		material.set_shader_parameter(&"base_color", source.albedo_color)
		material.set_shader_parameter(&"emission_color", source.emission if source.emission_enabled else Color.BLACK)
		material.set_shader_parameter(&"emission_energy", source.emission_energy_multiplier)
		material.set_shader_parameter(&"surface_properties", Vector3(source.roughness, source.metallic, source.metallic_specular))
		material.set_shader_parameter(&"tube_parameters", Vector2(dimensions.x, dimensions.z))
		state = {"mesh": mesh, "material": material, "original_mesh": original_mesh,
			"original_material": source, "original_bounds": node.custom_aabb}
		node.set_meta(STATE, state)
		node.mesh = mesh
		node.material_override = material
	var material: ShaderMaterial = state.material
	material.set_shader_parameter(&"start_point", first)
	material.set_shader_parameter(&"end_point", last)
	material.set_shader_parameter(&"sag", sag)
	var lower := first.min(last) - Vector3(0, sag, 0)
	node.custom_aabb = AABB(lower, first.max(last) - lower).grow(dimensions.z + 0.01)
	return true


static func _supports(source: StandardMaterial3D) -> bool:
	return source != null and source.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED \
		and source.cull_mode == BaseMaterial3D.CULL_DISABLED \
		and source.shading_mode == BaseMaterial3D.SHADING_MODE_PER_PIXEL \
		and source.diffuse_mode == BaseMaterial3D.DIFFUSE_BURLEY \
		and source.specular_mode == BaseMaterial3D.SPECULAR_SCHLICK_GGX \
		and source.albedo_texture == null and source.metallic_texture == null and source.roughness_texture == null \
		and source.emission_texture == null and not source.vertex_color_use_as_albedo and not source.normal_enabled \
		and not source.rim_enabled and not source.clearcoat_enabled and not source.anisotropy_enabled \
		and not source.ao_enabled and not source.heightmap_enabled and not source.subsurf_scatter_enabled \
		and not source.backlight_enabled and not source.refraction_enabled and not source.detail_enabled \
		and not source.disable_ambient_light and not source.no_depth_test and source.next_pass == null


static func _build(segments: int, sides: int) -> ArrayMesh:
	var vertices := PackedVector3Array()
	vertices.resize(segments * sides * 6)
	var at := 0
	for segment in segments:
		for side in sides:
			var angle := TAU * float(side) / sides
			var next := TAU * float(side + 1) / sides
			# The vertex shader interprets XYZ as segment, endpoint, and ring angle.
			var a := Vector3(segment, 0, angle)
			var b := Vector3(segment, 1, angle)
			var c := Vector3(segment, 1, next)
			var d := Vector3(segment, 0, next)
			vertices[at] = a
			vertices[at + 1] = b
			vertices[at + 2] = c
			vertices[at + 3] = a
			vertices[at + 4] = c
			vertices[at + 5] = d
			at += 6
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh if mesh.get_surface_count() == 1 else null


static func _release(node: MeshInstance3D, state: Dictionary) -> void:
	if state.is_empty():
		return
	if node.mesh == state.mesh:
		node.mesh = state.original_mesh
		node.custom_aabb = state.original_bounds
	if node.material_override == state.material:
		node.material_override = state.original_material
	node.remove_meta(STATE)
