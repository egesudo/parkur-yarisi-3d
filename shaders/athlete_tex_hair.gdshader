shader_type spatial;
// Textured hair & brows (MakeHuman CC0): the MakeHuman texture gives strands, alpha and shading;
// its colour is replaced by the athlete's hair colour (brightness kept relative to the texture mean).
render_mode cull_disabled;
uniform sampler2D tex : source_color, filter_linear_mipmap_anisotropic;
uniform vec3 hair_color : source_color = vec3(0.1, 0.07, 0.05);
uniform float mean_lum = 0.2;
uniform float detail : hint_range(0.0, 1.0) = 1.0;
uniform float sweat : hint_range(0.0, 1.0) = 0.25;
uniform vec3 swing = vec3(0.0);    // ponytail tip offset (m, model space) from AthleteLook's spring

void vertex() {
	VERTEX += swing * COLOR.r;     // COLOR.r: 0 at the tie .. 1 at the tip (0 for brows / other hair)
}

void fragment() {
	vec4 t = texture(tex, UV);
	float l = dot(t.rgb, vec3(0.3, 0.59, 0.11));
	ALBEDO = hair_color * clamp(l / max(mean_lum, 0.03), 0.35, 1.8);
	ALPHA = t.a;
	ALPHA_SCISSOR_THRESHOLD = 0.45;
	ROUGHNESS = mix(0.82, 0.55, sweat * 0.5);
	SPECULAR = 0.18;
	BACKLIGHT = hair_color * 0.3;
}
