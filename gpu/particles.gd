extends RefCounted

const ModVersion = preload("mod_version.gd")


static func convert(owner: Node, source: CPUParticles3D, version: String) -> Node3D:
	if DisplayServer.get_name() == "headless" or not ModVersion.matches(owner, version) or source.is_inside_tree() \
			or not source.one_shot or source.mesh == null or source.amount > 512 or source.lifetime > 5.0 \
			or source.emission_shape != CPUParticles3D.EMISSION_SHAPE_POINT:
		return source
	for surface in source.mesh.get_surface_count():
		var material := source.mesh.surface_get_material(surface)
		if material != null and not material is BaseMaterial3D:
			return source
	var speed := maxf(absf(source.initial_velocity_min), absf(source.initial_velocity_max))
	var lifetime := source.lifetime
	var size := source.mesh.get_aabb().size.length() * maxf(source.scale_amount_max, 1.0)
	var reach := speed * lifetime + 0.5 * source.gravity.length() * lifetime * lifetime + size + 1.0
	if not is_finite(reach) or reach > 64.0:
		return source
	var effect := GPUParticles3D.new()
	effect.convert_from_particles(source)
	if not source.name.is_empty():
		effect.name = source.name
	effect.transform = source.transform
	effect.cast_shadow = source.cast_shadow
	effect.use_fixed_seed = source.use_fixed_seed
	effect.seed = source.seed
	effect.visibility_aabb = AABB(-Vector3.ONE * reach, Vector3.ONE * (2.0 * reach))
	source.free()
	return effect
