shader_type spatial;
// Textured athlete extras in ONE shader (each extra shader costs ~7 s to compile on first web visit):
// mode 0 hair & brows (MakeHuman CC0): the texture gives strands, alpha and shading; its colour is
//        replaced by the athlete's hair colour (brightness kept relative to the texture mean).
// mode 1 short hair shells over the painted scalp (COLOR: r coverage, g shell layer 1/3..1).
// mode 2 running shoe (MakeHuman CC0 shoes06): dark parts take the shoe colour, bright ones the accent.
render_mode cull_disabled;
uniform int mode = 0;
uniform sampler2D tex : source_color, filter_linear_mipmap_anisotropic;
uniform vec3 hair_color : source_color = vec3(0.1, 0.07, 0.05);
uniform float mean_lum = 0.2;
uniform float curl = 0.0;          // shells: 0 straight cropped strands, 1 tight curls (round tufts)
uniform vec3 shoe : source_color = vec3(0.32, 0.36, 0.44);
uniform vec3 accent : source_color = vec3(0.92, 0.92, 0.94);
uniform float detail : hint_range(0.0, 1.0) = 1.0;
uniform float sweat : hint_range(0.0, 1.0) = 0.25;
uniform vec3 swing = vec3(0.0);    // ponytail tip offset (m, model space) from AthleteLook's spring

float h(vec2 p) { p = fract(p * vec2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
float n2(vec2 p) {
	vec2 i = floor(p), f = fract(p); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(h(i), h(i + vec2(1, 0)), f.x), mix(h(i + vec2(0, 1)), h(i + vec2(1, 1)), f.x), f.y);
}

void vertex() {
	if (mode == 0) {
		VERTEX += swing * COLOR.r;     // COLOR.r: 0 at the tie .. 1 at the tip (0 for brows / other hair)
	}
}

void fragment() {
	ALPHA_SCISSOR_THRESHOLD = 0.45;
	if (mode == 1) {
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
	} else if (mode == 2) {
		if (!FRONT_FACING) discard;   // closed mesh
		vec3 t = texture(tex, UV).rgb;
		float l = dot(t, vec3(0.3, 0.59, 0.11));
		float shade = clamp(pow(l / 0.32, 1.3), 0.25, 1.7);     // the texture's own shading keeps mesh / stitches readable
		float bright = smoothstep(0.45, 0.7, l);
		ALBEDO = mix(shoe * shade, accent * clamp(l / 0.75, 0.6, 1.1), bright);
		ALPHA = 1.0;
		ROUGHNESS = mix(0.78, 0.68, bright);
		SPECULAR = 0.22;
		BACKLIGHT = vec3(0.0);
	} else {
		vec4 t = texture(tex, UV);
		float l = dot(t.rgb, vec3(0.3, 0.59, 0.11));
		ALBEDO = hair_color * clamp(l / max(mean_lum, 0.03), 0.35, 1.8);
		ALPHA = t.a;
		ROUGHNESS = mix(0.82, 0.55, sweat * 0.5);
		SPECULAR = 0.18;
		BACKLIGHT = hair_color * 0.3;
	}
}
