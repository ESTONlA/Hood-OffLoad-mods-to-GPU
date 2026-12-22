extends RefCounted

const ModVersion = preload("mod_version.gd")
const TEMPLATE := """
shader_type sky;

uniform float pp_energy = 1.0;
const vec2 pp_size = vec2(%d.0, %d.0);

vec3 pp_texel(vec2 pp_pixel) {
	pp_pixel = mod(pp_pixel, pp_size);
	%s
}

void sky() {
	vec2 texel = SKY_COORDS * pp_size - vec2(0.5);
	vec2 pixel = floor(texel);
	vec2 weight = fract(texel);
	vec3 a = mix(pp_texel(pixel), pp_texel(pixel + vec2(1.0, 0.0)), weight.x);
	vec3 b = mix(pp_texel(pixel + vec2(0.0, 1.0)), pp_texel(pixel + vec2(1.0, 1.0)), weight.x);
	COLOR = mix(a, b, weight.y) * pp_energy;
}
"""

static var _shaders: Dictionary[String, Shader] = {}


static func create(owner: Object, version: String, resolution: Vector2, program: String) -> ShaderMaterial:
	if DisplayServer.get_name() == "headless" or not ModVersion.matches(owner, version):
		return null
	var source := TEMPLATE % [int(resolution.x), int(resolution.y), program]
	var shader: Shader = _shaders.get(source)
	if shader == null:
		shader = Shader.new()
		shader.code = source
		if shader.get_shader_uniform_list().is_empty():
			return null
		_shaders[source] = shader
	var result := ShaderMaterial.new()
	result.shader = shader
	return result
