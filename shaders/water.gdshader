shader_type spatial;
// Steeplechase pit water: tinted by the depth of the pit under it (deep at the barrier end,
// UV.y = 0, shallow at the far end), moving ripples, fresnel sky reflection.

render_mode blend_mix, depth_draw_opaque, cull_disabled;

uniform float pit_length = 3.66;
uniform vec3 deep_color : source_color = vec3(0.03, 0.22, 0.38);
uniform vec3 shallow_color : source_color = vec3(0.22, 0.62, 0.70);

float ripple(vec2 p, float t) {
	// incommensurate directions and wavelengths: no visible grid
	return sin(dot(p, vec2(0.83, 0.56)) * 5.3 + t * 2.1) * 0.45
		+ sin(dot(p, vec2(-0.41, 0.91)) * 7.9 - t * 1.6) * 0.3
		+ sin(dot(p, vec2(0.97, -0.24)) * 12.7 + t * 3.1) * 0.15;
}

void vertex() {
	VERTEX.y += ripple(VERTEX.xz, TIME) * 0.008;
}

void fragment() {
	vec2 p = UV * vec2(9.76, pit_length);
	float t = TIME;
	float e = 0.02;
	float h = ripple(p, t);
	float hx = ripple(p + vec2(e, 0.0), t);
	float hy = ripple(p + vec2(0.0, e), t);
	vec3 n = normalize(vec3(-(hx - h) / e * 0.012, 1.0, -(hy - h) / e * 0.012));
	NORMAL = (VIEW_MATRIX * vec4(n, 0.0)).xyz;
	float depth = 1.0 - UV.y;                     // UV.y: 0 at the barrier end of the plane
	ALBEDO = mix(shallow_color, deep_color, depth);
	ROUGHNESS = 0.12;
	METALLIC = 0.0;
	SPECULAR = 0.35;
	float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 4.0);
	ALPHA = mix(0.86, 0.97, fres);
	// foam where the water meets the rim and in the shallows
	float foam = smoothstep(0.85, 1.0, UV.y) * (0.5 + 0.5 * sin(p.x * 11.0 + t * 2.0));
	ALBEDO = mix(ALBEDO, vec3(0.92, 0.96, 1.0), foam * 0.35);
}
