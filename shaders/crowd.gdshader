shader_type spatial;
// Stadium spectators: a rigged human baked to vertex animation textures (tools/blender/crowd_vat.py)
// drawn with MultiMesh. Every instance picks its own look and plays its own clip:
//   INSTANCE_CUSTOM  x = seed, y = skin tone 0..1,
//                    z = hair (0 none, 1 short, 2 long, 3 ponytail, 4 curly, 5 cap, 6 beanie)
//                        + 8 * top (0 t-shirt, 1 long sleeve, 2 jacket, 3 tank top) + 32 * scarf
//                        + 64 * sector (CrowdDirector's stand sector 0..31),
//                    w = build 0..0.49 (+0.5 = female)
//   INSTANCE COLOR   rgb = top colour, a = trousers choice
// The sector's mode (CrowdDirector, one texel per sector in `sectors`: r previous mode, g mode,
// b time of the change, a excitement) decides what people do - several sectors share one
// MultiMesh, so a stand costs a few draw calls instead of one per sector. Each person
// reacts with their own delay and temperament.
//   modes: 0 calm, 1 applause, 2 standing ovation, 3 sit down, 4 "ohh"
//   clips: 0 sit_idle, 1 sit_lean, 2 sit_clap, 3 sit_ohh, 4 stand_up, 5 stand_cheer,
//          6 stand_clap, 7 stand_wave, 8 sit_down

uniform sampler2D vat : filter_nearest;
uniform int vat_frames = 1;
uniform float vat_fps = 15.0;
uniform float clip_start[9];
uniform float clip_len[9];
uniform float clip_loop[9];
uniform bool lod_low = false;        // far LOD: no cross-fade, approximate normals (no normal fetch)
uniform bool interp = true;          // blend between baked frames (near LOD only)
uniform bool face_detail = false;    // near LOD: eyes, brows, mouth, beard, glasses

global uniform float crowd_time;
uniform sampler2D sectors : filter_nearest;   // CrowdDirector: 1 texel per sector (RGBA float)
instance uniform float force_clip = -1.0;    // previews: play this clip at force_t
instance uniform float force_t = 0.0;

varying flat float v_part;   // mesh part (separate islands)
varying float v_cut;         // < 0 clothed, >= 0 bare skin: a distance along the limb, interpolated, so
                             // the sleeve / shorts hem cuts straight through the triangles (no teeth)
varying vec3 v_kind;         // which garment where clothed: top, trousers, shoes (blended per vertex)
varying float v_waist;       // standing height above the waistband (top above, trousers below), linear in
                             // height across the torso/hips seam so the belt line is level
varying vec4 v_cust;
varying vec4 v_col;

float clip_secs(int c) { return clip_len[c] / vat_fps; }

void sample_clip(int c, float t, int vid, float w, inout vec3 p, inout vec3 n) {
	float len = clip_len[c];
	bool loop = clip_loop[c] > 0.5;
	float f = t * vat_fps;
	f = loop ? mod(f, len) : clamp(f, 0.0, len - 1.0);
	int f0 = int(f);
	int f1 = loop ? (f0 + 1) % int(len) : min(f0 + 1, int(len) - 1);
	int row = int(clip_start[c]);
	float a = interp ? fract(f) : 0.0;
	vec3 p0 = texelFetch(vat, ivec2(vid, row + f0), 0).xyz;
	// far LOD: a soft normal facing the field (front = +Z) instead of the baked one
	vec3 n0 = lod_low ? vec3(p0.x * 3.0, 0.5, 1.0) : texelFetch(vat, ivec2(vid, vat_frames + row + f0), 0).xyz;
	if (a > 0.0) {
		p0 = mix(p0, texelFetch(vat, ivec2(vid, row + f1), 0).xyz, a);
		n0 = mix(n0, texelFetch(vat, ivec2(vid, vat_frames + row + f1), 0).xyz, a);
	}
	p += w * p0;
	n += w * n0;
}

// what this person does in `mode`, `t` seconds after their reaction to it
void pick(float mode, float t, float now, float seed, float exc, out int clip, out float ct) {
	float r2 = fract(seed * 13.17);
	float r3 = fract(seed * 71.31);
	int m = int(mode + 0.5);
	bool stands = r2 < exc;
	clip = r2 < 0.55 ? 0 : 1;               // calm: sit, or lean on the knees
	ct = now + seed * 9.0;
	if (fract(now * 0.05 + seed * 5.0) < 0.05) clip = 2;    // now and then a little applause
	if (m == 2 && stands) {
		if (t < clip_secs(4)) { clip = 4; ct = t; }
		else { clip = r3 < 0.45 ? 5 : (r3 < 0.8 ? 6 : 7); ct = t + seed * 3.0; }
	} else if (m == 3 && stands) {
		if (t < clip_secs(8)) { clip = 8; ct = t; }
	} else if (m == 4 && r3 < 0.75) {
		if (t < clip_secs(3) + 1.0) { clip = 3; ct = t; }
	} else if (m == 1 || m == 2) {
		clip = r3 < 0.85 ? 2 : clip;            // applause (and the ones who stay seated)
		ct = now + seed * 3.0;
	}
}

void vertex() {
	v_cust = INSTANCE_CUSTOM;
	v_col = COLOR;
	float seed = v_cust.x;
	int st = int(v_cust.z + 0.5) % 64;
	int hair = st % 8;
	bool scarf = st >= 32;
	float fem = step(0.5, v_cust.w);
	float girth = (v_cust.w - 0.5 * fem) * 2.0;
	int vid = int(UV2.x + 0.5);
	float part = UV2.y;
	v_part = part;
	float seg = floor(CUSTOM0.x + 0.5);
	int topk = (st / 8) % 4;
	float sleeve = topk == 0 ? 0.38 : (topk == 3 ? 0.0 : 1.0);
	float legs = fract(seed * 3.31) < 0.18 ? 0.5 : 1.0;          // shorts
	// segments: <= 1 head / neck (skin), 2 torso (top), 3 arm (sleeve), 4 hand (skin), 5 leg, 6 shoe
	sleeve = sleeve >= 1.0 ? 1.01 : sleeve;
	legs = legs >= 1.0 ? 1.01 : legs;
	bool hips = seg > 4.5 && seg < 5.5 && CUSTOM0.y > 1.05;      // 1.5 + height below the waistband
	v_cut = seg > 5.5 || hips ? -1.0 : seg > 4.5 ? CUSTOM0.y - legs : seg > 3.5 ? 1.0
		: seg > 2.5 ? CUSTOM0.y - sleeve : seg > 1.5 ? -1.0 : 1.0;
	v_kind = seg > 5.5 ? vec3(0, 0, 1) : seg > 4.5 ? vec3(0, 1, 0) : vec3(1, 0, 0);
	// torso: along = (z - 0.90) / 0.53, the waistband at z = 0.99; hips carry the same scale below 0
	v_waist = seg > 5.5 ? -1.0 : hips ? CUSTOM0.y - 1.5 : seg > 4.5 ? -0.002 : seg > 1.5 && seg < 2.5 ? CUSTOM0.y - 0.17 : 1.0;

	vec3 p = vec3(0.0);
	vec3 n = vec3(0.0);
	int clip;
	float ct;
	if (force_clip >= 0.0) {
		sample_clip(int(force_clip), force_t, vid, 1.0, p, n);
	} else {
		vec4 sd = texelFetch(sectors, ivec2(int(v_cust.z + 0.5) / 64, 0), 0);
		float c_prev = sd.r;
		float c_mode = sd.g;
		float c_t0 = sd.b;
		float c_exc = sd.a;
		float now = crowd_time;
		float t = now - c_t0 - fract(seed * 3.7) * 0.7;      // own reaction delay
		if (t < 0.0) {
			pick(c_prev, 1000.0, now, seed, c_exc, clip, ct);
			sample_clip(clip, ct, vid, 1.0, p, n);
		} else {
			pick(c_mode, t, now, seed, c_exc, clip, ct);
			float w = lod_low ? 1.0 : clamp(t / 0.3, 0.0, 1.0);
			sample_clip(clip, ct, vid, w, p, n);
			if (w < 1.0) {
				int c2;
				float t2;
				pick(c_prev, 1000.0, now, seed, c_exc, c2, t2);
				sample_clip(c2, t2, vid, 1.0 - w, p, n);
			}
		}
	}
	n = normalize(n);
	// build: belly and a little everywhere on torso and limbs; female: bust and hips
	float limbs = (CUSTOM0.x > 1.5 && CUSTOM0.x < 5.5) ? 1.0 : 0.0;
	p += n * (girth * (0.05 * CUSTOM0.z + 0.012 * limbs) + fem * 0.03 * CUSTOM0.w);
	// hide the hair styles / hats / scarf this person does not wear
	bool hidden = (part > 0.5 && part < 6.5 && abs(part - float(hair)) > 0.5) || (part > 6.5 && !scarf);
	VERTEX = hidden ? vec3(0.0) : p;
	NORMAL = n;
}

vec3 skin_tone(float k) {
	vec3 a = mix(vec3(0.93, 0.76, 0.64), vec3(0.80, 0.58, 0.42), smoothstep(0.0, 0.4, k));
	return mix(a, vec3(0.30, 0.18, 0.11), smoothstep(0.45, 1.0, k));
}

void fragment() {
	float seed = v_cust.x;
	int st = int(v_cust.z + 0.5) % 64;
	int top = (st / 8) % 4;
	bool fem = v_cust.w >= 0.5;
	vec3 skin = skin_tone(v_cust.y);
	float hk = fract(seed * 5.71);
	vec3 hair = hk < 0.35 ? vec3(0.025, 0.02, 0.018) : hk < 0.62 ? vec3(0.08, 0.045, 0.025)
		: hk < 0.78 ? vec3(0.20, 0.12, 0.06) : hk < 0.88 ? vec3(0.52, 0.40, 0.21)
		: hk < 0.94 ? vec3(0.32, 0.11, 0.04) : vec3(0.42, 0.41, 0.40);
	vec3 shirt = v_col.rgb;
	float tk = v_col.a;
	vec3 trousers = tk < 0.45 ? vec3(0.09, 0.14, 0.27) : tk < 0.7 ? vec3(0.04, 0.04, 0.05)
		: tk < 0.85 ? vec3(0.42, 0.36, 0.24) : vec3(0.28, 0.28, 0.30);
	vec3 shoe = fract(seed * 9.1) < 0.5 ? vec3(0.85) : vec3(0.06);
	float part = floor(v_part + 0.5);
	bool clothed = v_cut < 0.0;
	bool shoe_zone = v_kind.z > max(v_kind.x, v_kind.y);
	bool is_top = clothed && !shoe_zone && v_waist >= 0.0;
	vec3 c = skin;
	float rough = 0.75;
	if (part > 0.5 && part < 4.5) { c = hair; rough = 0.6; }
	else if (part > 4.5 && part < 5.5) c = mix(shirt, vec3(0.95), 0.15);                 // cap
	else if (part > 5.5 && part < 6.5) c = mix(shirt, vec3(0.05), 0.35);                 // beanie
	else if (part > 6.5) c = mod(floor(UV.x * 24.0), 2.0) < 1.0 ? shirt : vec3(0.95);   // scarf
	else if (is_top) c = shirt;
	else if (clothed && !shoe_zone) c = trousers;
	else if (clothed) c = shoe;
	if (top == 2 && is_top && part < 0.5) { c *= 0.55; rough = 0.45; }    // jacket
	if (face_detail && part < 0.5 && UV.y > 0.02 && !clothed) {
		vec2 f = UV;
		float fx = f.x - 0.5;
		if (abs(fx) < 0.25) {
			float eye = 1e3;
			for (int s = -1; s <= 1; s += 2) {
				vec2 e = vec2((fx - float(s) * 0.051) / 0.017, (f.y - 0.545) / 0.024);
				eye = min(eye, length(e));
				if (abs(f.y - 0.62) < 0.012 && abs(fx - float(s) * 0.052) < 0.032) c = mix(c, hair, 0.85);   // brows
				if (fract(seed * 17.3) < 0.15 && abs(length(e * vec2(0.017, 0.024)) - 0.026) < 0.004) c = vec3(0.05);  // glasses
			}
			if (eye < 1.0) c = eye < 0.55 ? vec3(0.06, 0.04, 0.03) : vec3(0.85, 0.82, 0.78);
			if (abs(fx) < 0.034 && abs(f.y - 0.305) < 0.011) c = skin * vec3(0.72, 0.45, 0.42);  // lips
			if (!fem && fract(seed * 23.9) < 0.35 && f.y < 0.42 && f.y > 0.05 && abs(f.y - 0.305) > 0.011)
				c = mix(c, hair, 0.75);                                                       // beard
		}
	}
	ALBEDO = c;
	ROUGHNESS = rough;
	SPECULAR = 0.3;
}
