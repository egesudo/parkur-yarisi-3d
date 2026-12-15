shader_type spatial;
// Stiff vinyl banner: diagonal two-colour stripes, white border, a slight sway in the wind.

render_mode cull_disabled;

uniform vec3 color_a : source_color = vec3(0.95, 0.3, 0.22);
uniform vec3 color_b : source_color = vec3(1.0, 0.85, 0.25);
uniform float width = 9.76;

void vertex() {
	float sway = sin(TIME * 2.3 + VERTEX.x * 0.8) * 0.025 * (0.5 - UV.y + 0.5);
	VERTEX.z += sway;
}

void fragment() {
	vec2 p = UV * vec2(width, 0.8);
	float stripe = step(0.5, fract((p.x + p.y) / 0.9));
	vec3 col = mix(color_a, color_b, stripe);
	float border = step(UV.y, 0.06) + step(0.94, UV.y);
	col = mix(col, vec3(0.97), clamp(border, 0.0, 1.0));
	ALBEDO = col;
	ROUGHNESS = 0.55;
}
