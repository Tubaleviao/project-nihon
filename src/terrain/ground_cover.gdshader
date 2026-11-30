shader_type spatial;
render_mode cull_disabled;
// Phase 247 — ground cover: a green gradient up the plant (UV.y), and a wind sway that grows with height.
uniform vec3 base_color : source_color = vec3(0.18, 0.32, 0.10);
uniform vec3 tip_color : source_color = vec3(0.45, 0.62, 0.22);
instance uniform float sway_amount = 0.06;
uniform float sway_speed = 1.4;

void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float phase = TIME * sway_speed + wp.x * 0.7 + wp.z * 0.5;
	float k = UV.y * UV.y;
	VERTEX.x += sin(phase) * sway_amount * k;
	VERTEX.z += cos(phase * 0.8) * sway_amount * k;
}

void fragment() {
	ALBEDO = mix(base_color, tip_color, UV.y);
	ROUGHNESS = 0.9;
}
