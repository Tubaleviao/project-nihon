shader_type spatial;
// Character material — pixel-art palette pipeline (docs/characters.md §17–§25, ROADMAP Phase 22).
//
// Replaces the per-part StandardMaterial3D albedo tint with a shared,
// parameterised ShaderMaterial: every character part samples ONE shared
// 256×1 palette texture (§19) and carries only per-instance colour indices
// and channel scalars (§20). A palette swap is a per-instance shader-parameter
// write (`set_instance_shader_parameter`) — no new texture asset and no new
// material per part; two characters with different palettes share the same GPU
// texture, shader, and material resource.
//
// The per-instance uniforms below are declared `instance uniform`: that is what
// makes `GeometryInstance3D.set_instance_shader_parameter` reach the shader.
// Without the `instance` keyword the write is a no-op at render time (the part
// renders the uniform's default, not the per-instance value) even though
// `get_instance_shader_parameter` still reads the stored value back.
//
// Mask channels (artist-authored, §17/§18):
//   color_mask_tex  R = Primary, G = Secondary, B = Accent
//   channel_tex     R = Metal, G = Emission, B = Wear   (§21/§22/§23)
//
// Unbound, both default to black (colour falls back to `base_index`, channels
// fall back to the per-instance scalars below). The public body masks at
// `textures/characters/player_{color_mask,channel}.png.raw` are all-black
// placeholders with the same result; the production pack overrides them. A real mask texture's channel is max()'d with the scalar so
// either drives the result — scalars now, authored masks later, one shader.

// Vertex colours (Phase 405): the public chibi parts carry no sheet of their own; each vertex says by its
// COLOR alpha what it is (`tools/chibi_shapes.py`): 1 untouched (palette, masks and sheet, which is also what
// a mesh without colours reads), 0.75 a tone of the base colour, 0.5 of the primary, 0.25 of the secondary,
// 0 its own colour. `own_colour` takes rgb for the whole mesh: item models, whose parts are coloured that way.
//
// Light steps (Phase 405, docs/art/character-style.md "Shading"): compiled with `TOON` defined
// (`CharacterMaterial.look_shader`) the light falls in three steps from above. Without it the material is
// lit as any other; the graphics option `character_look` picks which.

// Shared 256-entry palette (§19): nearest-filtered, no mipmaps, no tiling.
// `source_color` marks it as colour data (sRGB-decoded); `hint_default_black`
// so an unbound palette renders a flat neutral rather than sampling garbage.
uniform sampler2D palette_tex : source_color, hint_default_black, filter_nearest, repeat_disable;

// Colour-region masks (§17/§18): R=Primary, G=Secondary, B=Accent. Mask data —
// NOT a colour source, so no `source_color` hint.
uniform sampler2D color_mask_tex : hint_default_black, filter_nearest, repeat_disable;

// Material channels (§21/§22/§23): R=Metal, G=Emission, B=Wear. Mask data.
uniform sampler2D channel_tex : hint_default_black, filter_nearest, repeat_disable;

// Low-res detail/albedo texture (§24/§25): colour data, nearest-filtered.
uniform sampler2D detail_tex : source_color, hint_default_white, filter_nearest, repeat_disable;

// Per-instance palette indices (§20) — one byte each.
instance uniform int base_index : instance_index(0) = 0;
instance uniform int primary_index : instance_index(1) = 0;
instance uniform int secondary_index : instance_index(2) = 0;
instance uniform int accent_index : instance_index(3) = 0;

// Per-instance emission index, within the emission region (192–223, §22).
instance uniform int emission_index : instance_index(4) = 192;

// Per-instance channel scalars — the placeholder path; a real texture channel
// is max()'d in so either source drives the result.
instance uniform float metalness : hint_range(0.0, 1.0), instance_index(5) = 0.0;
instance uniform float emission_strength : hint_range(0.0, 1.0), instance_index(6) = 0.0;
instance uniform float roughness : hint_range(0.0, 1.0), instance_index(7) = 0.55;
instance uniform float wear : hint_range(0.0, 1.0), instance_index(8) = 0.0;

// 1 on an item model: its vertex colours are its colours (Phase 405).
instance uniform float own_colour : instance_index(9) = 0.0;
// Hair under a helmet is cut above this height of its mesh (Phase 405); the outline pass reads the same slot.
instance uniform float cut_above : instance_index(10) = 1000.0;

varying float mesh_y;

void vertex() {
	mesh_y = VERTEX.y;
}

#ifdef TOON
uniform float step_shade = 0.10;
uniform float step_bright = 0.72;
uniform float night_floor = 0.08;
#endif

vec3 palette_sample(int idx) {
	float u = (float(clamp(idx, 0, 255)) + 0.5) / 256.0;
	return texture(palette_tex, vec2(u, 0.5)).rgb;
}

void fragment() {
	if (mesh_y > cut_above) {
		discard;
	}
	vec4 cmask = texture(color_mask_tex, UV);
	vec4 ch = texture(channel_tex, UV);

	vec3 col = palette_sample(base_index);
	col = mix(col, palette_sample(primary_index), cmask.r);
	col = mix(col, palette_sample(secondary_index), cmask.g);
	col = mix(col, palette_sample(accent_index), cmask.b);
	if (own_colour > 0.5 || COLOR.a < 0.125) {
		col = COLOR.rgb;
	} else if (COLOR.a < 0.375) {
		col = palette_sample(secondary_index) * COLOR.rgb;
	} else if (COLOR.a < 0.625) {
		col = palette_sample(primary_index) * COLOR.rgb;
	} else if (COLOR.a < 0.875) {
		col = palette_sample(base_index) * COLOR.rgb;
	} else {
		col *= texture(detail_tex, UV).rgb;
	}

	float m = max(ch.r, metalness);
	float e = max(ch.g, emission_strength);
	float w = max(ch.b, wear);

	// Wear desaturates and darkens toward a grimy tone (§23).
	float lum = dot(col, vec3(0.299, 0.587, 0.114));
	col = mix(col, vec3(lum) * 0.4, w);

	ALBEDO = col;
	METALLIC = m;
	ROUGHNESS = roughness;
	EMISSION = palette_sample(emission_index) * e;
#ifdef TOON
	// No sheen and no reflections, only the steps; a trace of the colour stays in the dark, so a face reads at night.
	METALLIC = m * 0.3;
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
	EMISSION += col * night_floor;
#endif
}

#ifdef TOON
// Light painted from above: the normal leans up before it is compared with the light, then falls in two edges
// (shade, lit, bright). The sun's shadow has an edge of its own; a lamp keeps its falloff with distance.
void light() {
	vec3 up = (VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz;
	float facing = dot(normalize(NORMAL + up * 0.25), LIGHT);
	float steps = smoothstep(step_shade - 0.03, step_shade + 0.03, facing) * 0.78
		+ smoothstep(step_bright - 0.03, step_bright + 0.03, facing) * 0.22;
	float reach = LIGHT_IS_DIRECTIONAL ? smoothstep(0.35, 0.65, ATTENUATION) : ATTENUATION;
	DIFFUSE_LIGHT += LIGHT_COLOR / PI * steps * reach;
	float glint = smoothstep(0.90, 0.93, dot(NORMAL, normalize(LIGHT + VIEW))) * METALLIC;
	SPECULAR_LIGHT += LIGHT_COLOR / PI * glint * reach;
}
#endif
