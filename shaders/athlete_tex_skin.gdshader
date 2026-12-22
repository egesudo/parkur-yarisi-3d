shader_type spatial;
// Textured athlete skin (MakeHuman CC0 albedo + per-vertex masks (COLOR: r hair coverage, g stubble,
// b cavity) + procedural pores / strands, and a skin light model that works the same on the web
// (Compatibility has no SSS): wrapped diffuse with a red terminator band, GGX lobe, rim sheen.
render_mode cull_back;
#include "res://shaders/athlete_bones.gdshaderinc"

void vertex() {
	SKIN_VERTEX
}
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic;
// shared anatomy detail (muscle separations + surface veins) baked on the MakeHuman base-mesh UV
uniform sampler2D anatomy_normal : hint_normal, filter_linear_mipmap_anisotropic;
uniform float definition : hint_range(0.0, 2.0) = 0.8;   // lean, muscular builds read stronger
uniform vec3 tint : source_color = vec3(1.0);
uniform vec3 hair_color : source_color = vec3(0.06, 0.045, 0.035);
uniform float hair_density = 1.0;
uniform float stubble = 0.0;
uniform float base_roughness = 0.52;
uniform float pores = 0.12;
uniform float sweat : hint_range(0.0, 1.0) = 0.25;
uniform float exertion : hint_range(0.0, 1.0) = 0.0;
uniform float detail : hint_range(0.0, 1.0) = 1.0;   // graphics quality: 1 high, 0.45 medium, 0 low

varying float v_rough;

float h(vec2 p) { p = fract(p * vec2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
float n2(vec2 p) {
	vec2 i = floor(p), f = fract(p); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(h(i), h(i + vec2(1, 0)), f.x), mix(h(i + vec2(0, 1)), h(i + vec2(1, 1)), f.x), f.y);
}

void fragment() {
	vec3 c = texture(albedo_tex, UV).rgb * tint;
	float cav = COLOR.b;
	// exertion: flush where the blood comes up first (light skin shows it, dark skin barely)
	c = mix(c, c * vec3(1.18, 0.86, 0.84), exertion * 0.35 * (1.0 - cav * 0.3));
	// muscle grooves read under flat light too
	c *= mix(1.0, cav, 0.35);
	float fade = detail * clamp(1.5 - 2.0 * fwidth(UV.x * 1400.0), 0.0, 1.0);
	// hair painted on the scalp (follicles + short strands), stubble dots on the jaw
	float cov = COLOR.r * hair_density;
	float strand = n2(UV * vec2(2600.0, 900.0));
	float hm = clamp(cov * (0.75 + 0.5 * mix(0.5, strand, fade)) - 0.05, 0.0, 1.0);
	vec3 hc = hair_color * (0.7 + 0.6 * strand);
	c = mix(c, hc, hm);
	float dots = mix(0.5, step(0.55, n2(UV * 5200.0)), fade);
	c = mix(c, c * 0.5 + hair_color * 0.35, COLOR.g * stubble * (0.6 + 0.4 * dots));
	ALBEDO = c;
	vec2 p = UV * 1400.0;
	float a = n2(p), bx = n2(p + vec2(1.3, 0.0)), by = n2(p + vec2(0.0, 1.3));
	vec2 slope = vec2(bx - a, by - a) * pores * fade * (1.0 - hm);
	vec2 an = (texture(anatomy_normal, UV).xy * 2.0 - 1.0) * definition * 1.6 * (1.0 + 0.25 * exertion) * (1.0 - hm);
	NORMAL_MAP = normalize(vec3(an - slope, 1.0)) * 0.5 + 0.5;
	float oil = n2(UV * 40.0) * 0.08;
	ROUGHNESS = mix(mix(clamp(base_roughness - oil + a * 0.08, 0.3, 0.75), 0.3, sweat * 0.6), 0.75, hm);
	SPECULAR = mix(0.42, 0.55, sweat);
	AO = mix(1.0, cav, 0.8);
	AO_LIGHT_AFFECT = 0.25;
	SSS_STRENGTH = 0.25 * (1.0 - hm) * detail;
	BACKLIGHT = c * vec3(1.0, 0.45, 0.32) * 0.12;
}

void light() {
	float ndl = dot(NORMAL, LIGHT);
	float wrap = 0.4;
	float d = clamp((ndl + wrap) / (1.0 + wrap), 0.0, 1.0);
	float lam = clamp(ndl, 0.0, 1.0);
	// the band where light bleeds past the terminator is red (blood under the skin)
	vec3 scatter = vec3(1.0, 0.42, 0.3) * max(d - lam, 0.0) * 0.55;
	DIFFUSE_LIGHT += (lam + scatter) * ATTENUATION * LIGHT_COLOR / PI;
	vec3 H = normalize(VIEW + LIGHT);
	float ndh = max(dot(NORMAL, H), 0.0);
	float r = max(ROUGHNESS, 0.08);
	float a2 = r * r * r * r;
	float dd = ndh * ndh * (a2 - 1.0) + 1.0;
	float D = a2 / (PI * dd * dd);
	float F = 0.028 + 0.972 * pow(1.0 - max(dot(VIEW, H), 0.0), 5.0);
	float vis = 0.25 / max(dot(NORMAL, VIEW) * lam + 0.05, 0.05);
	SPECULAR_LIGHT += D * F * vis * lam * ATTENUATION * LIGHT_COLOR * 0.6;
}
