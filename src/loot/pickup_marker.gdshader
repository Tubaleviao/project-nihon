// Phase 403 — the soft marker under a dropped item: a ring on the ground and a faint upright glint over it, so a drop shows
// in tall grass and at night. One mesh for every drop (a multimesh); past `end_m` from the camera an instance collapses
// to a point, so far drops cost no pixels.
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled;

uniform vec3 tint : source_color = vec3(1.0, 0.93, 0.7);
uniform float strength = 0.6;
uniform float end_m = 40.0;
uniform float fade_m = 10.0;
uniform float lift_m = 0.6;

varying float near;

void vertex() {
	float d = distance(MODEL_MATRIX[3].xyz, CAMERA_POSITION_WORLD);
	near = clamp((end_m - d) / fade_m, 0.0, 1.0);
	if (d >= end_m) {
		VERTEX = vec3(0.0);
	}
	// Drawn at its place on the screen but as if `lift_m` nearer the eye: a slope or a tuft no longer cuts the flat ring.
	vec4 seen = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	seen.xyz *= max(0.5, 1.0 - lift_m / max(length(seen.xyz), 0.001));
	POSITION = PROJECTION_MATRIX * seen;
}

void fragment() {
	float a;
	if (COLOR.r > 0.5) {
		// The glint: brightest at the ground, gone at the top and the sides.
		float side = 1.0 - abs(UV.x * 2.0 - 1.0);
		a = pow(1.0 - UV.y, 2.0) * side * side * 0.45;
	} else {
		float r = length(UV * 2.0 - 1.0);
		a = smoothstep(0.62, 0.84, r) * (1.0 - smoothstep(0.84, 1.0, r));
	}
	ALBEDO = tint;
	ALPHA = a * strength * near * (0.85 + 0.15 * sin(TIME * 2.5));
}
