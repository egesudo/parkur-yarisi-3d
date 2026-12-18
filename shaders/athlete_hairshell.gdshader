shader_type spatial;
// Short hair: 3 shells over the painted scalp (COLOR: r coverage, g shell layer 1/3..1).
// Strands are cut per pixel; outer shells keep fewer, thinner strands -> soft, cropped volume.
render_mode cull_back;
uniform vec3 hair_color : source_color = vec3(0.06, 0.045, 0.035);
uniform float curl = 0.0;          // 0 straight cropped strands, 1 tight curls (round tufts)
uniform float detail : hint_range(0.0, 1.0) = 1.0;
uniform float sweat : hint_range(0.0, 1.0) = 0.25;

float h(vec2 p) { p = fract(p * vec2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
float n2(vec2 p) {
	vec2 i = floor(p), f = fract(p); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(h(i), h(i + vec2(1, 0)), f.x), mix(h(i + vec2(0, 1)), h(i + vec2(1, 1)), f.x), f.y);
}

void fragment() {
	float layer = COLOR.g;
	if (layer > 0.4 && (length(VERTEX) > 14.0 || detail < 0.2)) discard;   // far away / low quality: first shell only
	float s = mix(n2(UV * vec2(2600.0, 900.0)), n2(UV * 1500.0) * 0.6 + n2(UV * 4200.0) * 0.4, curl);
	float keep = s * COLOR.r - layer * 0.42 - (1.0 - COLOR.r) * layer * 0.6;   // thin out at the hairline
	keep -= layer * (1.0 - abs(dot(NORMAL, VIEW))) * 0.45;      // grazing view: shell gaps would show as streaks
	if (keep < 0.18) discard;
	ALBEDO = hair_color * (0.6 + 0.6 * s) * mix(0.75, 1.05, layer);
	ROUGHNESS = 0.72;
	SPECULAR = 0.25;
	BACKLIGHT = hair_color * 0.25;
}
