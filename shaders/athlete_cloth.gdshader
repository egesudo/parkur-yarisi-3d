shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;
// Athlete kit fabric: knit structure (lycra wales, sock ribbing, shoe mesh), compression folds
// where the body bends (waist, lower back, armpits, hip crease, inner thigh, back of the knee,
// sock at the ankle), a satin sheen at grazing angles and dark sweat patches that spread
// over the race (driven by AthleteLook).

#include "res://shaders/athlete_common.gdshaderinc"

uniform vec3 base_color : source_color = vec3(0.14, 0.2, 0.38);
uniform float base_roughness : hint_range(0.0, 1.0) = 0.6;
uniform float base_metallic : hint_range(0.0, 1.0) = 0.0;
uniform int kind = 0;            // 0 lycra singlet / tights, 1 sock, 2 trim (piping, badge), 3 shoe mesh,
                                 // 4 plain; -1: merged kit (one draw call) - per vertex: COLOR.rgb colour
                                 // (muscle cavity included), COLOR.a = (kind + roughness) / 5
uniform float sweat : hint_range(0.0, 1.0) = 0.25;
uniform float detail : hint_range(0.0, 1.0) = 1.0;
uniform vec2 jiggle = vec2(0.0);   // same as the skin: the tights follow the leg
uniform float flutter = 0.0;       // bib lift (m) in the running wind

void vertex() {
	VERTEX += ath_jiggle(UV2, jiggle);
	if (ath_region(UV2) == 11) {
		// pinned bib: the lower middle lifts off the chest and ripples (never into the body)
		float m = 1.0 - UV2.y;
		float w = 0.5 + 0.5 * sin(TIME * 38.0 + VERTEX.x * 45.0) * sin(TIME * 23.0 + 1.3);
		VERTEX += vec3(0.0, 0.3, 1.0) * flutter * m * (0.35 + 0.65 * w);
	}
}

float folds(int r, float a, float t) {
	float h = 0.0;
	float w = ath_noise(vec2(a * 16.0, t * 24.0), 16.0);          // irregular spacing / strength
	if (r == 1) {
		h += 0.6 * ath_band(t, 0.13, 0.27) * exp(-pow(ath_adist(a, 0.25) / 0.09, 2.0))
			* sin((t + 0.006 * sin(a * 75.4) + 0.01 * w) * 6.2832 / 0.026);               // front waist
		h += 0.8 * ath_band(t, 0.11, 0.22) * exp(-pow(ath_adist(a, 0.75) / 0.07, 2.0))
			* sin(t * 6.2832 / 0.022);                                                     // lower back
		for (int s = 0; s < 2; s++) {
			float c = float(s) * 0.5;
			float o = (a - c) * (s == 0 ? 1.0 : -1.0);
			h += 0.7 * ath_band(t, 0.40, 0.53) * exp(-pow(ath_adist(a, c) / 0.055, 2.0))
				* sin((t + o * 0.9) * 6.2832 / 0.02);                                      // armpits
		}
		h += 0.25 * ath_band(t, 0.0, 0.10) * exp(-pow(ath_adist(a, 0.25) / 0.06, 2.0))
			* sin((t + ath_adist(a, 0.25) * 1.4 + 0.008 * w) * 6.2832 / 0.024);            // crotch fan
	} else if (r == 2) {
		h += ath_band(t, 0.03, 0.11) * exp(-pow(ath_adist(a, 0.28) / 0.09, 2.0))
			* sin((t - (a - 0.28) * 0.4) * 6.2832 / 0.02);                                 // hip crease
		h += 0.7 * ath_band(t, 0.02, 0.16) * exp(-pow(ath_adist(a, 0.52) / 0.06, 2.0))
			* sin((t + (a - 0.52) * 1.2) * 6.2832 / 0.022);                                // inner thigh
		h += 0.6 * ath_band(t, 0.35, 0.44) * exp(-pow(ath_adist(a, 0.75) / 0.12, 2.0))
			* sin(t * 6.2832 / 0.014);                                                     // back of the knee
		h += 0.5 * ath_band(t, 0.85, 0.94) * sin((t + 0.006 * sin(a * 25.13)) * 6.2832 / 0.012);  // sock at the ankle
	}
	return h * 0.0012 * (0.35 + 0.65 * ath_noise(vec2(a * 10.0 + 3.0, t * 18.0), 10.0));
}

float knit(vec2 m, float period, float fade, int kind) {
	if (fade <= 0.0 || kind == 4) return 0.0;
	if (kind == 1) return fade * 0.00006 * sin(m.x * 6.2832 / 0.002);                     // sock ribs
	if (kind == 3) {                                                                       // shoe mesh
		float n = ath_noise(m * vec2(700.0, 700.0), period * 700.0);
		return fade * 0.00012 * smoothstep(0.3, 0.7, n);
	}
	if (kind == 2) return 0.0;
	float wale = sin(m.x * 6.2832 * 900.0);
	float course = ath_noise(m * vec2(450.0, 1100.0), period * 450.0);
	return fade * (0.000012 * wale + 0.00001 * course);
}

float wet_mask(int r, float a, float t) {
	if (r != 1) return 0.35 * ath_band(t, 0.0, 0.12);                                       // legs: little
	float chest = ath_band(t, 0.40, 0.64) * exp(-pow(ath_adist(a, 0.25) / (0.03 + 0.25 * (t - 0.40)), 2.0));
	float back = ath_band(t, 0.28, 0.64) * exp(-pow(ath_adist(a, 0.75) / (0.04 + 0.18 * (t - 0.28)), 2.0));
	float pits = ath_band(t, 0.43, 0.54) * (exp(-pow(ath_adist(a, 0.0) / 0.05, 2.0)) + exp(-pow(ath_adist(a, 0.5) / 0.05, 2.0)));
	return clamp(chest + back + pits, 0.0, 1.0);
}

void fragment() {
	int r = ath_region(UV2);
	float a = (r == 2 || r == 3) ? ath_canon(UV.x, UV2) : UV.x;
	float t = ath_t(UV);
	float circ = ath_circ(r, t);
	vec2 m = vec2(a * circ, t);
	float fade = detail * ath_fade(t * 1800.0);
	int kd = kind;
	vec3 bc = base_color;
	float br = base_roughness;
	float bmet = base_metallic;
	if (kind < 0) {
		float c5 = COLOR.a * 5.0 + 0.001;
		kd = int(floor(c5));
		br = fract(c5);
		bc = COLOR.rgb;
		bmet = kd == 2 ? 0.25 : 0.0;
	}
	bool body = kd <= 1;             // folds only where the fabric wraps the body

	float e = 0.0004;
	float da = e / circ;
	float fb = body ? 1.0 : 0.0;
	float h0 = fb * folds(r, a, t) + knit(m, circ, fade, kd);
	float hx = fb * folds(r, a + da, t) + knit(m + vec2(e, 0.0), circ, fade, kd);
	float hy = fb * folds(r, a, t + e) + knit(m + vec2(0.0, e), circ, fade, kd);
	vec2 slope = vec2(hx - h0, hy - h0) / e;

	float valley = fb * clamp(-folds(r, a, t) / 0.0012, 0.0, 1.0);
	float wet = (kd == 0) ? smoothstep(0.35, 0.9, sweat) * wet_mask(r, a, t) : 0.0;
	wet *= 0.75 + 0.25 * ath_noise(m * 40.0, floor(circ * 40.0 + 0.5));

	vec3 col = bc * (1.0 - 0.12 * valley * detail);
	if (kind >= 0) {
		col *= mix(1.0, COLOR.r, 0.75);   // the tight kit follows the muscle grooves (baked cavity)
		AO = COLOR.r;
	}
	col *= 1.0 - 0.3 * wet;
	ALBEDO = col;
	METALLIC = bmet;
	ROUGHNESS = clamp(br - 0.22 * wet + (kd == 1 ? 0.1 : 0.0), 0.05, 1.0);
	NORMAL_MAP = normalize(vec3(-slope.x * ath_xsign(r, UV2), -slope.y, 1.0)) * 0.5 + 0.5;
	NORMAL_MAP_DEPTH = 1.0;
	if (kd == 0) {
		RIM = 0.35;                      // lycra sheen at grazing angles
		RIM_TINT = 0.55;
	}
}
