shader_type canvas_item;
// Radial speed streaks at the screen edges (first-person sprint / boost). intensity 0..1.
uniform float intensity = 0.0;
uniform float aspect = 1.78;

float hash(float n) { return fract(sin(n) * 43758.5453); }

void fragment() {
	vec2 p = UV - 0.5;
	p.x *= aspect;
	float r = length(p);
	float a = atan(p.y, p.x);
	float ray = floor(a * 70.0);
	float h = hash(ray);
	float flow = fract(h * 13.0 + r * 1.4 - TIME * (1.4 + h * 1.8));
	float streak = step(0.72, h) * smoothstep(0.0, 0.2, flow) * smoothstep(0.75, 0.3, flow);
	float edge = smoothstep(0.45, 0.95, r);
	float vignette = smoothstep(0.55, 1.1, r) * 0.35;
	COLOR = vec4(vec3(1.0), streak * edge * 0.32 * intensity);
	COLOR = mix(COLOR, vec4(0.0, 0.0, 0.0, 1.0), vignette * intensity * (1.0 - COLOR.a));
	COLOR.a = max(COLOR.a, vignette * intensity);
}
