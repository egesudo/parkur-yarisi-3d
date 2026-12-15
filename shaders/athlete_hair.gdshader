shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;
// Hair and brows: strand-wise colour variation and grooves, an anisotropic highlight band
// across the strands, and a broken, strand-shaped edge at the hairline / brow outline (alpha
// scissor, so no sorting). Sweat darkens and wets the hairline.
// Hair shell UV: x around the head, y crown (0) -> hairline (1): strands run along y.
// Brow patch UV: x along the brow (inner -> tail), y across it: strands run along x.

#include "res://shaders/athlete_common.gdshaderinc"

uniform vec3 base_color : source_color = vec3(0.24, 0.15, 0.1);
uniform float base_roughness : hint_range(0.0, 1.0) = 0.55;
uniform bool brow = false;
uniform float sweat : hint_range(0.0, 1.0) = 0.25;
uniform float detail : hint_range(0.0, 1.0) = 1.0;
uniform vec3 swing = vec3(0.0);    // ponytail tip offset (m, model space) from AthleteLook's spring

void vertex() {
	if (ath_region(UV2) == 10) {
		VERTEX += swing * pow(1.0 - UV2.y, 1.4);   // 0 at the tie, full at the tip
	}
}

void fragment() {
	int r = ath_region(UV2);
	// strand space: s across the strands, l along them
	float s = brow ? (1.0 - UV.y) * 0.012 : UV.x * 0.55;
	float hv = ath_t(UV);                 // crown 0 -> hairline 1 (brow: across)
	float l = brow ? UV.x * 0.05 : hv * 0.20;
	float period = brow ? 1.0e6 : 0.55 * 1400.0;
	float fade = detail * ath_fade(s * 1400.0);

	float n1 = ath_noise(vec2(s * 1400.0, l * 12.0), period);
	float n2 = ath_noise(vec2(s * 380.0, l * 5.0), period * 380.0 / 1400.0);
	float strand = mix(0.5, n1, fade) * 0.6 + n2 * 0.4;
	float e = 0.0002;
	float ns = ath_noise(vec2((s + e) * 1400.0, l * 12.0), period);
	float groove = (mix(0.5, ns, fade) - mix(0.5, n1, fade)) * 0.6;

	vec3 col = base_color * mix(0.7, 1.25, strand);
	float edge = 0.0;
	if (r == 6) edge = smoothstep(0.80, 1.0, hv);                                     // hairline
	else if (brow) edge = max(1.0 - smoothstep(0.0, 0.3, min(UV.y, 1.0 - UV.y)) , smoothstep(0.85, 1.0, UV.x));
	float wet = sweat * (r == 6 ? smoothstep(0.6, 1.0, hv) : 0.0);
	col *= 1.0 - 0.25 * wet;

	ALBEDO = col;
	ROUGHNESS = mix(base_roughness - 0.05, 0.3, wet);
	SPECULAR = 0.32;
	ANISOTROPY = brow ? 0.0 : 0.55 * detail;
	NORMAL_MAP = normalize(brow ? vec3(0.0, -groove * 2.0, 1.0) : vec3(-groove * 5.0, 0.0, 1.0)) * 0.5 + 0.5;
	NORMAL_MAP_DEPTH = 1.0;
	// strand-shaped edge: thin strands drop out first
	ALPHA = (edge > 0.0) ? step(edge, mix(n1, n2, 0.35) * 0.9 + 0.08) : 1.0;
	ALPHA_SCISSOR_THRESHOLD = 0.5;
}
