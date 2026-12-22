shader_type spatial;
// The small parts of a textured athlete, merged into one surface by scripts/import/athlete_import.gd
// (one draw call instead of five, and one shader to compile). UV2.x = part:
// 0 long hair, 5 brows (MakeHuman CC0): the texture gives strands, alpha and shading; its colour is
//   replaced by the athlete's hair colour (brightness kept relative to the texture mean).
// 1 short hair shells over the painted scalp (COLOR: r coverage, g shell layer 1/3..1).
// 2 running shoe (MakeHuman CC0 shoes06): dark parts take the shoe colour, bright ones the accent.
// 3 eye, 4 lashes: their texture times the eye tint.
// shadow_body: the simplified shadow-only body (athlete_import.gd), drawn in the shadow pass alone.
render_mode cull_disabled;
#include "res://shaders/athlete_bones.gdshaderinc"
uniform sampler2D hair_tex : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D brow_tex : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D shoe_tex : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D eye_tex : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D lash_tex : source_color, filter_linear_mipmap_anisotropic;
uniform vec3 hair_color : source_color = vec3(0.1, 0.07, 0.05);
uniform vec3 brow_color : source_color = vec3(0.08, 0.056, 0.04);
uniform vec3 eye_tint : source_color = vec3(1.0);
uniform float hair_lum = 0.2;
uniform float brow_lum = 0.2;
uniform bool shadow_body = false;
uniform float curl = 0.0;          // shells: 0 straight cropped strands, 1 tight curls (round tufts)
uniform vec3 shoe : source_color = vec3(0.32, 0.36, 0.44);
uniform vec3 accent : source_color = vec3(0.92, 0.92, 0.94);
uniform float detail : hint_range(0.0, 1.0) = 1.0;
uniform float sweat : hint_range(0.0, 1.0) = 0.25;
uniform vec3 swing = vec3(0.0);    // ponytail tip offset (m, model space) from AthleteLook's spring

varying flat int part;

float h(vec2 p) { p = fract(p * vec2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
float n2(vec2 p) {
	vec2 i = floor(p), f = fract(p); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(h(i), h(i + vec2(1, 0)), f.x), mix(h(i + vec2(0, 1)), h(i + vec2(1, 1)), f.x), f.y);
}

void vertex() {
	SKIN_VERTEX
	part = shadow_body ? 6 : int(UV2.x + 0.5);
	if (part == 0) {
		VERTEX += swing * COLOR.r;     // COLOR.r: 0 at the tie .. 1 at the tip
	}
}

void fragment() {
	ALPHA_SCISSOR_THRESHOLD = 0.45;
	vec2 dx = dFdx(UV), dy = dFdy(UV);   // taken here: inside the branches they are undefined
	if (part == 6) {
		ALBEDO = vec3(0.0);
		ALPHA = 1.0;
	} else if (part == 1) {
		if (!FRONT_FACING) discard;   // shells are single-sided
		float layer = COLOR.g;
		if (layer > 0.4 && (length(VERTEX) > 14.0 || detail < 0.2)) discard;   // far away / low quality: first shell only
		float s = mix(n2(UV * vec2(2600.0, 900.0)), n2(UV * 1500.0) * 0.6 + n2(UV * 4200.0) * 0.4, curl);
		float keep = s * COLOR.r - layer * 0.42 - (1.0 - COLOR.r) * layer * 0.6;   // thin out at the hairline
		keep -= layer * (1.0 - abs(dot(NORMAL, VIEW))) * 0.45;      // grazing view: shell gaps would show as streaks
		if (keep < 0.18) discard;
		ALBEDO = hair_color * (0.6 + 0.6 * s) * mix(0.75, 1.05, layer);
		ALPHA = 1.0;
		ROUGHNESS = 0.72;
		SPECULAR = 0.25;
		BACKLIGHT = hair_color * 0.25;
	} else if (part == 2) {
		if (!FRONT_FACING) discard;   // closed mesh
		vec3 t = textureGrad(shoe_tex, UV, dx, dy).rgb;
		float l = dot(t, vec3(0.3, 0.59, 0.11));
		float shade = clamp(pow(l / 0.32, 1.3), 0.25, 1.7);     // the texture's own shading keeps mesh / stitches readable
		float bright = smoothstep(0.45, 0.7, l);
		ALBEDO = mix(shoe * shade, accent * clamp(l / 0.75, 0.6, 1.1), bright);
		ALPHA = 1.0;
		ROUGHNESS = mix(0.78, 0.68, bright);
		SPECULAR = 0.22;
		BACKLIGHT = vec3(0.0);
	} else if (part == 3) {
		ALBEDO = textureGrad(eye_tex, UV, dx, dy).rgb * eye_tint;
		ALPHA = 1.0;
		ROUGHNESS = 0.05;             // wet cornea
		SPECULAR = 0.75;
		BACKLIGHT = vec3(0.0);
#if CURRENT_RENDERER != RENDERER_COMPATIBILITY
		CLEARCOAT = 1.0;
		CLEARCOAT_ROUGHNESS = 0.02;
#endif
	} else if (part == 4) {
		vec4 t = textureGrad(lash_tex, UV, dx, dy);
		ALBEDO = t.rgb * eye_tint;
		ALPHA = t.a;
		ALPHA_SCISSOR_THRESHOLD = 0.5;
		ROUGHNESS = 0.2;
		SPECULAR = 0.5;
		BACKLIGHT = vec3(0.0);
	} else {
		bool brow = part == 5;
		vec4 t = brow ? textureGrad(brow_tex, UV, dx, dy) : textureGrad(hair_tex, UV, dx, dy);
		vec3 hair_c = brow ? brow_color : hair_color;
		float l = dot(t.rgb, vec3(0.3, 0.59, 0.11));
		ALBEDO = hair_c * clamp(l / max(brow ? brow_lum : hair_lum, 0.03), 0.35, 1.8);
		ALPHA = t.a;
		ROUGHNESS = mix(0.82, 0.55, sweat * 0.5);
		SPECULAR = 0.18;
		BACKLIGHT = hair_c * 0.3;
	}
}
