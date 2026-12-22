extends RefCounted

const CODE := """
#version 450
layout(local_size_x = 64) in;
layout(set = 0, binding = 0, std430) restrict buffer Pixels { uint rgba[]; };
layout(push_constant, std430) uniform Params {
	ivec4 job;
	ivec4 region;
	vec4 a;
	vec4 b;
	vec4 c;
	vec4 d;
	uvec4 colors;
	uvec4 extra;
} p;

uint encode_rgba(vec4 color) {
	uvec4 rgb = uvec4(clamp(color, 0.0, 1.0) * 255.0);
	return rgb.x | (rgb.y << 8) | (rgb.z << 16) | (rgb.w << 24);
}

uint board(ivec2 pixel) {
	vec2 xy = ((vec2(pixel) + 0.5) / vec2(p.job.xy) * 2.0 - 1.0) * vec2(p.a.x, -p.a.x);
	float dist = length(xy);
	if (dist > p.a.x) return 0u;
	float angle = mod(degrees(atan(xy.x, xy.y)) + p.c.y, 360.0);
	bool even = int(angle / p.a.w) % 2 == 0;
	uint ink = p.colors.x;
	float wire = p.a.x * 2.0 / float(p.job.x) * p.c.x;
	if (dist <= p.a.y) {
		ink = p.colors.z;
	} else if (dist <= p.a.z) {
		ink = p.colors.w;
	} else if (dist <= p.b.w) {
		bool ring = (dist >= p.b.x && dist <= p.b.y) || dist >= p.b.z;
		ink = ring ? (even ? p.colors.z : p.colors.w) : (even ? p.colors.x : p.colors.y);
		float edge = mod(angle, p.a.w);
		if (min(edge, p.a.w - edge) * radians(1.0) * dist < wire) ink = p.extra.x;
	}
	if (any(lessThan(abs(vec4(dist) - vec4(p.a.z, p.b.xyz)), vec4(wire))) || abs(dist - p.b.w) < wire) {
		ink = p.extra.x;
	}
	return ink;
}

bool opaque_at(ivec2 pixel) {
	if (any(lessThan(pixel, ivec2(0))) || any(greaterThanEqual(pixel, p.job.xy))) return false;
	return (rgba[p.extra.y + uint(pixel.y * p.job.x + pixel.x)] >> 24) >= 128u;
}

vec3 style_hsv(vec3 rgb, bool ammo) {
	float hi = max(max(rgb.r, rgb.g), rgb.b);
	float lo = min(min(rgb.r, rgb.g), rgb.b);
	float range = hi - lo;
	float hue = 0.0;
	if (range > 0.0) {
		if (hi == rgb.r) hue = (rgb.g - rgb.b) / range;
		else if (hi == rgb.g) hue = 2.0 + (rgb.b - rgb.r) / range;
		else hue = 4.0 + (rgb.r - rgb.g) / range;
	}
	float sat = hi > 0.0 ? range / hi : 0.0;
	sat = ammo ? min(1.0, sat * p.b.x) : sat * p.a.y;
	float val = ammo ? min(1.0, hi * p.b.y) : p.a.z + hi * p.a.w;
	vec3 hue_rgb = clamp(abs(mod(hue + vec3(0.0, 4.0, 2.0), 6.0) - 3.0) - 1.0, 0.0, 1.0);
	return val * mix(vec3(1.0), hue_rgb, sat);
}

uint icon_pixel(uint index, ivec2 pixel) {
	uint color = rgba[p.extra.y + index];
	bool ammo = p.a.x > 0.0;
	if ((color >> 24) >= 128u) return encode_rgba(vec4(style_hsv(unpackUnorm4x8(color).rgb, ammo), 1.0));
	if (ammo && (opaque_at(pixel + ivec2(-1, 0)) || opaque_at(pixel + ivec2(1, 0))
			|| opaque_at(pixel + ivec2(0, -1)) || opaque_at(pixel + ivec2(0, 1)))) return 0xff000000u;
	return 0u;
}

void main() {
	uint index = gl_GlobalInvocationID.x;
	if (index >= uint(p.job.w)) return;
	ivec2 q = ivec2(int(index) % p.job.x, int(index) / p.job.x);
	if (any(lessThan(q, p.region.xy)) || any(greaterThanEqual(q, p.region.zw))) return;
	if (p.job.z == 4) {
		rgba[index] = icon_pixel(index, q);
	} else if (p.job.z == 3) {
		rgba[index] = board(q);
	} else if (p.job.z == 2) {
		vec2 local = (vec2(q) + 0.5 - vec2(p.job.xy) * 0.5) / (vec2(p.job.xy) * 0.5);
		float radius = length(local);
		float alpha = clamp(1.0 - radius, 0.0, 1.0);
		alpha = alpha * alpha * (radius < p.a.x ? p.a.y : 1.0);
		alpha *= p.c.x + p.c.y * (1.0 - abs(local.x));
		rgba[index] = encode_rgba(vec4(p.b.rgb, alpha));
	} else {
		uint original = rgba[index];
		vec3 rgb = unpackUnorm4x8(original).rgb;
		rgb = p.job.z == 0 ? rgb * p.a.rgb : (rgb - p.a.rgb) / p.b.rgb * p.c.rgb + p.d.rgb;
		rgba[index] = (encode_rgba(vec4(rgb, 0.0)) & 0x00ffffffu) | (original & 0xff000000u);
	}
}
"""
