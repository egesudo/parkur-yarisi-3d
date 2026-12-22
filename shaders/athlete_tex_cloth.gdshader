shader_type spatial;
// Textured-athlete kit: colour zones cut per pixel from the rest-pose (around, height) baked in UV,
// so hems and panels are crisp whatever the body topology. Bib / shoes keep the vertex colours.
render_mode cull_back;
#include "res://shaders/athlete_bones.gdshaderinc"
uniform vec3 c_kit : source_color;
uniform vec3 c_short : source_color;
uniform vec3 c_panel : source_color;
uniform vec3 c_piping : source_color;
uniform vec3 c_badge : source_color;
uniform vec3 c_sock : source_color;
uniform int style = 0;     // 0 side, 1 band, 2 split, 3 stripe
uniform float body_k = 1.0;   // athlete scale: rest-pose stretch of the UV metric
uniform float detail : hint_range(0.0, 1.0) = 1.0;
uniform float sweat : hint_range(0.0, 1.0) = 0.25;
uniform float flutter = 0.0;   // bib lift (m) in the running wind

void vertex() {
	SKIN_VERTEX
	if (int(floor(UV2.x + 0.01)) == 11) {
		// pinned bib: the lower middle lifts off the chest and ripples (never into the body)
		float m = 1.0 - UV2.y;
		float w = 0.5 + 0.5 * sin(TIME * 38.0 + VERTEX.x * 45.0) * sin(TIME * 23.0 + 1.3);
		VERTEX += vec3(0.0, 0.3, 1.0) * flutter * m * (0.35 + 0.65 * w);
	}
}
const float HIP = 0.93;
const bool OS_DBG = false;

int torso_key(float z, float ang, float x) {
	float rad = radians(ang);
	bool front = sin(rad) > 0.0;
	float fs = degrees(acos(min(abs(cos(rad)), 1.0)));
	float ax = abs(x);
	if (z > 1.47) return 0;
	if (z < 0.99) return 2;
	if (front) {
		if (z > 1.385 + 1.6 * pow(max(0.0, ax - 0.05), 1.3) && ax < 0.075) return 0;
		if (z > 1.33 && ax > 0.105 + max(0.0, 1.42 - z) * 0.2) return 0;
	} else {
		bool strap = ax > 0.055 && ax < 0.105 && z > 1.40;
		if (z > 1.30 && ax > 0.10 - (z - 1.30) * 0.3 && !strap) return 0;
		if (z > 1.45) return 0;
	}
	if (style == 1 && z > 1.225 && z < 1.305) return 3;
	if (style == 2 && z > 1.27) return 3;
	if (style == 3 && fs > 76.0 && z < 1.33) return 3;
	if (fs < 36.0) return 3;
	if (fs < 45.0) return 4;
	return 1;
}

int leg_key(float z, float ang, bool right) {
	if (z > 0.585) {
		float d = abs(mod(ang - (right ? 180.0 : 0.0) + 180.0, 360.0) - 180.0);
		return (d < 12.0 && z < 0.93) ? 4 : 2;
	}
	if (z > 0.11 && z < 0.405) return z > 0.38 ? 6 : 7;
	return 0;
}

int kkey(int r, float vb, float ang, float x, bool right) {
	return r == 1 ? torso_key(vb, ang, x) : leg_key(HIP - vb, ang, right);
}

#if CURRENT_RENDERER != RENDERER_COMPATIBILITY
// (left out of the web renderer: ANGLE / D3D11 takes seconds to compile these loops)
// distance (m) to the nearest cut: x = distance, y = 1 hem (open edge), 2 seam (panel join)
vec2 edge_dist(int r, float vb, float ang, float x, bool right, int k) {
	float dpm = r == 1 ? 382.0 : 820.0;          // degrees around per metre of surface
	vec3 dirs[6] = vec3[](vec3(1, 0, 0), vec3(-1, 0, 0), vec3(0, dpm, 0), vec3(0, -dpm, 0), vec3(0, 0, 1), vec3(0, 0, -1));
	vec2 best = vec2(1.0, 0.0);
	int n = r == 1 ? 6 : 4;
	for (int i = 0; i < n; i++) {
		vec3 d = dirs[i];
		float lo = 0.0, hi = -1.0;
		int other = k;
		for (int st = 1; st <= 2; st++) {
			float s = 0.0055 * float(st);
			int kk = kkey(r, vb + d.x * s, ang + d.y * s, x + d.z * s, right);
			if (kk != k) { hi = s; other = kk; break; }
			lo = s;
		}
		if (hi < 0.0) continue;
		for (int b = 0; b < 4; b++) {
			float m = 0.5 * (lo + hi);
			int kk = kkey(r, vb + d.x * m, ang + d.y * m, x + d.z * m, right);
			if (kk != k) { hi = m; other = kk; } else { lo = m; }
		}
		float dd = 0.5 * (lo + hi);
		if (dd < best.x) best = vec2(dd, other == 0 ? 1.0 : 2.0);
	}
	return best;
}
#endif

float h(vec2 p) { p = fract(p * vec2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }

void fragment() {
	int r = int(floor(UV2.x + 0.01));
	vec3 col = COLOR.rgb;
	float rough = fract(COLOR.a * 5.0 + 0.001);
	if (r == 1 || r == 2) {
		float ang = mod(UV.x * 360.0, 360.0);
		float vb = 1.0 - UV.y;
		int k = r == 1 ? torso_key(vb, ang, 1.0 - UV2.y) : leg_key(HIP - vb, ang, fract(UV2.x + 0.1) > 0.35);
		if (k == 0) discard;
		vec3 cs[8] = vec3[](vec3(0.0), c_kit, c_short, c_panel, c_piping, c_badge, c_piping, c_sock);
		float rs[8] = float[](0.5, 0.62, 0.55, 0.6, 0.4, 0.5, 0.6, 0.75);
		col = cs[k];
		rough = rs[k];
		// knit: fine wale lines + fibre noise
		vec2 kp = vec2(UV.x * (r == 1 ? 520.0 : 260.0), vb * 220.0);
		float fade = detail * clamp(1.5 - 2.0 * max(fwidth(kp.x), fwidth(kp.y)), 0.0, 1.0);   // no moire at a distance
		float wale = (sin(kp.x * 6.2831) * 0.5) * fade;
		vec2 nm = vec2(wale * 0.25, (h(floor(kp)) - 0.5) * 0.15 * fade);
		col *= 0.97 + 0.06 * wale;
		// --- fabric strain from the skinned surface vs the rest metric baked in UV (v = rest height in m)
		vec3 px = dFdx(VERTEX), py = dFdy(VERTEX);
		vec2 tx = dFdx(vec2(UV.x, vb)), ty = dFdy(vec2(UV.x, vb));
		float det = tx.x * ty.y - ty.x * tx.y;
		float stretch = 1.0;
		if (abs(tx.x) + abs(ty.x) < 0.25 && abs(det) > 1e-12)
			stretch = length((py * tx.x - px * ty.x) / det) / body_k;
		float comp = smoothstep(0.93, 0.75, stretch) * 0.8;   // bunched along the limb: folds
		float ph = vb / (r == 1 ? 0.022 : 0.015) + 0.35 * sin(radians(ang) * 3.0 + vb * 37.0);
		float wf = clamp(1.5 - 3.0 * fwidth(ph), 0.0, 1.0);
		wf *= detail;
		nm.y += comp * wf * cos(ph * 6.2831) * 0.55;
		col *= mix(1.0, 0.94 + 0.06 * sin(ph * 6.2831), comp * wf);
#if CURRENT_RENDERER != RENDERER_COMPATIBILITY
		// --- hems and seams (only where they can resolve on screen)
		float px_m = fwidth(vb);
		if (px_m < 0.004 && detail > 0.5) {
			float near = clamp(2.0 - px_m / 0.0015, 0.0, 1.0);
			vec2 e = edge_dist(r, vb, ang, 1.0 - UV2.y, fract(UV2.x + 0.1) > 0.35, k);
			float along = ang * (r == 1 ? 0.0026 : 0.0012) + vb;
			float aa = max(px_m * 0.7, 0.0002);
			if (e.y == 1.0) {
				float band = 1.0 - smoothstep(0.0095, 0.0095 + aa, e.x);         // folded-over hem
				col *= mix(1.0, 0.93, band * near);
				float roll = smoothstep(0.0, 0.0016, e.x);                       // rolled edge: shade + catch light
				col *= mix(0.72, 1.0, roll) * (1.0 + 0.1 * (1.0 - abs(e.x - 0.0024) / 0.0012) * step(abs(e.x - 0.0024), 0.0012));
				float dash = smoothstep(0.25, 0.4, abs(fract(along / 0.0032) - 0.5) * 2.0);
				for (int l = 0; l < 2; l++) {                                    // twin-needle coverstitch
					float line = 1.0 - smoothstep(0.00035, 0.00035 + aa, abs(e.x - (0.0058 + 0.0022 * float(l))));
					col *= 1.0 - 0.28 * line * (1.0 - dash * 0.6) * near;
					nm.y -= line * near * 0.25;
				}
			} else if (e.y == 2.0) {
				float zig = abs(fract(along / 0.0042) * 2.0 - 1.0);              // flatlock zigzag over the join
				float stitch = 1.0 - smoothstep(0.12, 0.12 + aa / 0.0026, abs(e.x / 0.0026 - zig));
				float groove = 1.0 - smoothstep(0.0, 0.0007 + aa, e.x);
				col *= (1.0 - 0.3 * groove) * (1.0 - 0.22 * stitch * near * step(e.x, 0.0026));
				rough += 0.05 * step(e.x, 0.0026);
			}
		}
#endif
		NORMAL_MAP = normalize(vec3(nm, 1.0)) * 0.5 + 0.5;
	}
	ALBEDO = (r == 2 && OS_DBG) ? vec3(fract(UV.x * 8.0), fract(UV2.x), fract((1.0 - UV.y) * 10.0)) : col;
	ROUGHNESS = clamp(rough - sweat * 0.08, 0.05, 0.95);   // damp lycra goes a little glossier
	SPECULAR = 0.5;
}
