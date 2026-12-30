shader_type spatial;
// Phase 405 — the character's outline: the same mesh again, pushed out along its normals and seen from inside, as a
// second pass of the character material (docs/art/character-style.md "Shading"). The line keeps its width on screen
// between two bounds in metres, so it neither vanishes at the default camera nor swallows a hand far away.
// Lit by the ambient light alone: it darkens with the night instead of glowing in it.
render_mode cull_front, shadows_disabled, specular_disabled;

uniform vec3 ink : source_color = vec3(0.27, 0.13, 0.17);
uniform float pixels = 1.5;
uniform float min_width = 0.0035;
uniform float max_width = 0.013;

// The same slot as in character_material.gdshader: hair under a helmet has no outline above the cut either.
instance uniform float cut_above : instance_index(10) = 1000.0;

varying float mesh_y;

void vertex() {
	mesh_y = VERTEX.y;
	float dist = length((MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz);
	float pixel = 2.0 * dist / (abs(PROJECTION_MATRIX[1][1]) * VIEWPORT_SIZE.y);
	float width = clamp(pixel * pixels, min_width, max_width);
	// Worn gear is stretched differently along each axis: the push is `width` along the surface's true normal.
	vec3 scale = vec3(length(MODEL_MATRIX[0].xyz), length(MODEL_MATRIX[1].xyz), length(MODEL_MATRIX[2].xyz));
	VERTEX += normalize(NORMAL / scale) * width / scale;
}

void fragment() {
	if (mesh_y > cut_above) {
		discard;
	}
	ALBEDO = ink;
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
}

void light() {
}
