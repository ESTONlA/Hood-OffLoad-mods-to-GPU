shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform vec3 start_point;
uniform vec3 end_point;
uniform float sag;
uniform vec2 tube_parameters;
uniform vec4 base_color : source_color;
uniform vec4 emission_color : source_color;
uniform float emission_energy;
uniform vec3 surface_properties;

vec3 curve_point(float index) {
	float t = index / tube_parameters.x;
	return mix(start_point, end_point, t) - vec3(0.0, sag * 4.0 * t * (1.0 - t), 0.0);
}

void vertex() {
	vec3 a = curve_point(VERTEX.x);
	vec3 b = curve_point(VERTEX.x + 1.0);
	vec3 span = normalize(end_point - start_point);
	vec3 axis = abs(span.y) < 0.98 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0);
	vec3 side = normalize(cross(span, axis));
	vec3 along = normalize(b - a);
	vec3 normal = normalize(cross(along, cross(side, along)));
	vec3 radial = normal * cos(VERTEX.z) + cross(along, normal) * sin(VERTEX.z);
	VERTEX = mix(a, b, VERTEX.y) + radial * tube_parameters.y;
	NORMAL = radial;
}

void fragment() {
	ALBEDO = base_color.rgb;
	ROUGHNESS = surface_properties.x;
	METALLIC = surface_properties.y;
	SPECULAR = surface_properties.z;
	EMISSION = emission_color.rgb * emission_energy;
}
