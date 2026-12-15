shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;
// Athlete skin: subsurface scattering, pores and fine creases, superficial veins (forearm,
// elbow, hand, upper arm, calf, neck) that stand out more with exertion, flush on the face
// and neck, and sweat: a wet sheen plus beads that grow over the race (driven by AthleteLook).
// All detail is analytic in the part's own metric coordinates and fades out before it can
// shimmer, so distant runners stay clean.

#include "res://shaders/athlete_common.gdshaderinc"

uniform vec3 base_color : source_color = vec3(0.86, 0.66, 0.52);
uniform float base_roughness : hint_range(0.0, 1.0) = 0.52;
uniform float sweat : hint_range(0.0, 1.0) = 0.25;
uniform float exertion : hint_range(0.0, 1.0) = 0.0;
uniform float detail : hint_range(0.0, 1.0) = 1.0;
uniform vec2 jiggle = vec2(0.0);   // soft-tissue drop (m) of the left / right leg after a foot strike

void vertex() {
	VERTEX += ath_jiggle(UV2, jiggle);
}

// one vein: around-coordinate path a(t) = a0 + slope (t - t0) + wiggle, active t0..t1
float vein(float a, float t, float circ, float t0, float t1, float a0, float slope, float wig, float freq, float width) {
	float env = smoothstep(t0, t0 + 0.035, t) * (1.0 - smoothstep(t1 - 0.035, t1, t));
	if (env <= 0.0) return 0.0;
	float av = a0 + slope * (t - t0) + wig * sin(t * freq + a0 * 17.0);
	float d = ath_adist(a, av) * circ;
	float w = width * (0.75 + 0.25 * sin(t * 61.0 + a0 * 5.0));
	return env * exp(-(d * d) / (w * w));
}

float veins(int r, float a, float t, float circ) {
	float v = 0.0;
	if (r == 3) {
		// canonical arm: 0 outer (back of the hand), 0.25 front (thumb side), 0.5 inner (palm side)
		v += vein(a, t, circ, 0.12, 0.33, 0.17, 0.10, 0.008, 34.0, 0.0024);         // cephalic, upper arm
		v += vein(a, t, circ, 0.20, 0.33, 0.43, 0.05, 0.006, 41.0, 0.0022);         // basilic, upper arm
		v += vein(a, t, circ, 0.31, 0.38, 0.27, 2.60, 0.004, 50.0, 0.0024);         // median cubital (diagonal)
		v += vein(a, t, circ, 0.33, 0.58, 0.20, 0.30, 0.012, 38.0, 0.0022);         // cephalic, forearm
		v += vein(a, t, circ, 0.36, 0.57, 0.47, -0.05, 0.016, 47.0, 0.0018);        // median antebrachial
		v += vein(a, t, circ, 0.40, 0.57, 0.62, 0.10, 0.010, 33.0, 0.0018);         // basilic, forearm
		v += vein(a, t, circ, 0.585, 0.665, 0.95, 0.60, 0.010, 70.0, 0.0016);       // back of the hand
		v += vein(a, t, circ, 0.585, 0.665, 0.07, -0.50, 0.010, 64.0, 0.0016);
	} else if (r == 2) {
		// canonical leg: 0 outer, 0.25 front, 0.5 inner, 0.75 back; skin between hem and sock
		v += vein(a, t, circ, 0.44, 0.62, 0.55, 0.15, 0.012, 30.0, 0.0024);         // great saphenous
		v += vein(a, t, circ, 0.47, 0.60, 0.66, -0.2, 0.014, 44.0, 0.0016);         // calf branch
	} else if (r == 1) {
		v += vein(a, t, circ, 0.63, 0.75, 0.10, -0.25, 0.006, 40.0, 0.0028);        // external jugular, left
		v += vein(a, t, circ, 0.63, 0.75, 0.40, 0.25, 0.006, 40.0, 0.0028);         // right
	}
	return v;
}

// beads of sweat: one candidate per 4 mm cell, more cells occupied as sweat rises
vec3 beads(vec2 m, float amount, float period) {
	vec2 c = m * 250.0;
	vec2 i = floor(c);
	float best = 0.0;
	float grad_x = 0.0;
	float grad_y = 0.0;
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			vec2 cell = i + vec2(float(x), float(y));
			vec2 key = vec2(mod(cell.x, period), cell.y);
			float h = ath_hash(key);
			if (h > amount) continue;
			vec2 centre = cell + vec2(ath_hash(key + 3.1), ath_hash(key + 7.7)) * 0.8 + 0.1;
			float rad = 0.16 + 0.22 * ath_hash(key + 11.3);
			vec2 d = (c - centre) / vec2(1.0, 1.35);          // a little longer than wide
			float q = 1.0 - dot(d, d) / (rad * rad);
			if (q > best) {
				best = q;
				float s = 1.0 / (rad * rad * sqrt(max(q, 0.02)));
				grad_x = -d.x * s;
				grad_y = -d.y / 1.35 * s;
			}
		}
	}
	return vec3(clamp(best, 0.0, 1.0), grad_x, grad_y);
}

float pores(vec2 m, float period, float fade) {
	if (fade <= 0.0) return 0.0;
	float p = ath_noise(m * 1800.0, period * 1800.0);
	float c = ath_noise(m * vec2(260.0, 700.0), period * 260.0);       // fine creases
	return fade * (-0.00004 * smoothstep(0.62, 0.95, p) + 0.00002 * (c - 0.5));
}

void fragment() {
	int r = ath_region(UV2);
	float a = (r == 2 || r == 3) ? ath_canon(UV.x, UV2) : UV.x;
	float t = ath_along(r, ath_t(UV));
	float circ = ath_circ(r, t);
	vec2 m = vec2(a * circ, t);

	float fade = detail * ath_fade(t * 1800.0);
	float vis = detail * (0.28 + 0.72 * exertion);

	// height field: pores + veins; slopes by finite differences in metres
	float e = 0.0003;
	float da = e / circ;
	float vh = veins(r, a, t, circ);
	float h0 = pores(m, circ, fade) + 0.0007 * vis * vh;
	float hx = pores(m + vec2(e, 0.0), circ, fade) + 0.0007 * vis * veins(r, a + da, t, circ);
	float hy = pores(m + vec2(0.0, e), circ, fade) + 0.0007 * vis * veins(r, a, t + e, circ);
	vec2 slope = vec2(hx - h0, hy - h0) / e;
	float xs = ath_xsign(r, UV2);

	// where sweat gathers: face and neck most, then shoulders / arms, legs least
	float zone = 0.5;
	if (r == 7) zone = 1.0;
	else if (r == 1) zone = mix(0.7, 1.0, smoothstep(0.5, 0.65, t));
	else if (r == 3) zone = 0.75;
	else if (r == 2) zone = 0.5;
	else if (r == 4) zone = 0.3;
	float wet = clamp(sweat * zone, 0.0, 1.0);

	vec3 drop = vec3(0.0);
	if (detail > 0.5 && wet > 0.15) {
		drop = beads(m, (wet - 0.15) * 0.42, floor(circ * 250.0 + 0.5));
		drop.x *= ath_fade(t * 250.0);
		slope += drop.yz * 0.35 * drop.x;
	}

	vec3 col = base_color;
	col *= 0.96 + 0.08 * ath_noise(m * 30.0, floor(circ * 30.0 + 0.5));            // mottling
	vec3 flush = vec3(1.07, 0.93, 0.91);
	float fl = (r == 7 ? 0.6 : (r == 1 ? 0.4 * smoothstep(0.55, 0.7, t) : 0.0)) * exertion;
	if (r == 2) fl += 0.35 * exp(-pow((t - 0.52) / 0.03, 2.0));                     // knees
	if (r == 4) fl += 0.3;                                                           // knuckles
	col *= mix(vec3(1.0), flush, fl);
	col = mix(col, col * vec3(0.80, 0.88, 0.98), clamp(vh * vis, 0.0, 1.0) * 0.35); // veins
	col *= 1.0 - 0.06 * wet;
	// muscle definition baked by the generator (vertex colour = cavity between the bellies):
	// darker, warmer and more matte in the grooves, so the forms read even without SSAO
	float cav = COLOR.a;                 // rgb = tint (lips), a = cavity
	col *= COLOR.rgb;
	col *= mix(vec3(1.0), vec3(0.82, 0.74, 0.72), (1.0 - cav) / 0.38) * mix(0.9, 1.0, cav);
	// oilier over the forehead / nose / shoulders, drier elsewhere: breaks the plastic sheen
	float oil = (r == 7 ? 0.08 : (r == 1 ? 0.04 * smoothstep(0.75, 0.9, t) : 0.0));
	float rough_var = 0.07 * (ath_noise(m * 9.0, floor(circ * 9.0 + 0.5)) - 0.5);

	ALBEDO = col;
	AO = cav;
	AO_LIGHT_AFFECT = 0.2;
	ROUGHNESS = mix(mix(clamp(base_roughness + rough_var - oil + 0.12 * (1.0 - cav), 0.25, 0.8), 0.24, wet * 0.85), 0.05, drop.x);
	SPECULAR = mix(0.42, 0.6, max(wet, drop.x));
	NORMAL_MAP = normalize(vec3(-slope.x * xs, -slope.y, 1.0)) * 0.5 + 0.5;
	NORMAL_MAP_DEPTH = 1.0;
	SSS_STRENGTH = 0.32 * detail;
	BACKLIGHT = base_color * vec3(0.9, 0.35, 0.25) * 0.18;
}
