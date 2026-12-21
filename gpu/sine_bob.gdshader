shader_type spatial;

uniform float elapsed = 0.0;
uniform float speed = 2.0;
uniform float phase_step = 0.35;
uniform float amplitude = 0.12;

void vertex() {
	VERTEX.y += sin(elapsed * speed + float(INSTANCE_ID) * phase_step) * amplitude;
}
