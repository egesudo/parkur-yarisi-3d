// Shared helpers for the athlete shaders (skin / cloth / hair).
//
// Mesh data written by tools/blender/models_athlete.py:
//   UV  = (around the part 0..1, metres along the part)      for lofted parts
//   UV2 = (region id [+0.5 on the right side], 0..1 along)
// Regions: 1 torso+neck, 2 leg, 3 arm, 4 finger, 5 shoe, 6 hair shell, 7 head+ears,
//          8 eyes, 9 brows+lips, 0 other.
// Around coordinate on torso / limbs: 0 = +X (the athlete's left), 0.25 front, 0.5 -X, 0.75 back.
// ath_canon() mirrors right limbs so 0 = outer, 0.25 front, 0.5 inner, 0.75 back on both sides.

float ath_hash(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

// value noise, periodic in x with the given period (cells) so it closes around a limb
float ath_noise(vec2 p, float period) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float x0 = mod(i.x, period);
	float x1 = mod(i.x + 1.0, period);
	float a = ath_hash(vec2(x0, i.y));
	float b = ath_hash(vec2(x1, i.y));
	float c = ath_hash(vec2(x0, i.y + 1.0));
	float d = ath_hash(vec2(x1, i.y + 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

// glTF stores V flipped: the generator's "metres along" / "0..1 down the part" is 1 - UV.y here.
// Tangent space: TANGENT follows +UV.x, BINORMAL follows -UV.y, i.e. +along.
float ath_t(vec2 uv) {
	return 1.0 - uv.y;
}

int ath_region(vec2 uv2) {
	return int(floor(uv2.x + 0.01));
}

// Soft-tissue jiggle after a foot strike: thigh and calf bellies drop and spring back.
// jig = (left, right) displacement in metres from AthleteLook. Skin and cloth both call this
// with the same data, so the tights move with the leg skin and no seam opens.
vec3 ath_jiggle(vec2 uv2, vec2 jig) {
	if (ath_region(uv2) != 2) {
		return vec3(0.0);
	}
	float a = 1.0 - uv2.y;                     // 0 at the hip .. 1 at the ankle (glTF flips V)
	float j = fract(uv2.x) > 0.25 ? jig.y : jig.x;
	float m = exp(-pow((a - 0.24) / 0.11, 2.0)) + 0.8 * exp(-pow((a - 0.66) / 0.07, 2.0));
	return vec3(0.0, -j * m, 0.0);
}

bool ath_right(vec2 uv2) {
	return fract(uv2.x + 0.01) > 0.25;
}

// x of a tangent-space slope: right limbs run their around-coordinate backwards
float ath_xsign(int r, vec2 uv2) {
	return ((r == 2 || r == 3) && ath_right(uv2)) ? -1.0 : 1.0;
}

float ath_canon(float a, vec2 uv2) {
	return ath_right(uv2) ? fract(0.5 - a) : a;
}

// shortest distance between two around-coordinates (0..0.5)
float ath_adist(float a, float b) {
	return abs(fract(a - b + 0.5) - 0.5);
}

// 1 inside [lo, hi] with soft edges (a quarter of the width each)
float ath_band(float x, float lo, float hi) {
	float e = 0.25 * (hi - lo);
	return smoothstep(lo, lo + e, x) * (1.0 - smoothstep(hi - e, hi, x));
}

// approximate circumference (m) of a part at metres-along t, for metric detail
float ath_circ(int r, float t) {
	if (r == 1) return mix(0.80, 1.05, smoothstep(0.1, 0.5, t)) * (1.0 - 0.62 * smoothstep(0.58, 0.66, t));
	if (r == 2) return mix(0.56, 0.24, smoothstep(0.05, 0.9, t));
	if (r == 3) return mix(0.36, 0.17, smoothstep(0.1, 0.58, t));
	if (r == 4) return 0.055;
	if (r == 5) return 0.30;
	if (r == 6 || r == 7) return 0.55;
	return 0.3;
}

// metres along for parts whose UV.y is a 0..1 fraction (head, hair shell)
float ath_along(int r, float v) {
	return (r == 6 || r == 7) ? v * 0.34 : v;
}

// how many noise cells a detail spans per pixel -> 1 when well resolved, 0 when it would shimmer
float ath_fade(float coord) {
	return 1.0 - smoothstep(0.35, 0.9, fwidth(coord));
}
