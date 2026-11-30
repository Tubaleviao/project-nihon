shader_type spatial;
render_mode cull_disabled, diffuse_lambert, specular_disabled;
// Phase 247 — ground cover: a tuft or bush with a wind sway. Vertex alpha is the height share (0 at the root, 1 at the
// tip), vertex rgb the shading and the instance colour the kind's tint; the root never moves, the tip leans most.
uniform float sway_amount = 0.14;
uniform float sway_speed = 1.7;

void vertex() {
	vec3 world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float phase = dot(world.xz, vec2(0.37, 0.23)) + TIME * sway_speed;
	float gust = sin(phase) + 0.5 * sin(phase * 2.3 + world.x * 0.11);
	float h = COLOR.a;
	VERTEX.x += gust * sway_amount * h * h;
	VERTEX.z += cos(phase * 0.8) * sway_amount * 0.6 * h * h;
}

void fragment() {
	ALBEDO = COLOR.rgb;
	ROUGHNESS = 1.0;
}
