shader_type spatial;
// Infield inside the kerb: mowed grass rectangle with a white border, red "D" areas at both
// ends (field-event zones), javelin sector lines. World-space XZ.
uniform vec3 grass_a : source_color = vec3(0.32, 0.56, 0.20);
uniform vec3 grass_b : source_color = vec3(0.38, 0.64, 0.24);
uniform vec3 d_color : source_color = vec3(0.66, 0.26, 0.19);
uniform vec3 line_color : source_color = vec3(0.95, 0.95, 0.92);
uniform vec2 grass_half = vec2(42.0, 33.5);
uniform float stripe = 6.0;

varying vec3 wpos;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float line_mask(float x, float w) {
	float fw = max(fwidth(x), 1e-4);
	return 1.0 - smoothstep(w * 0.5 - fw, w * 0.5 + fw, abs(x));
}

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 p = wpos.xz;
	bool grass = abs(p.x) <= grass_half.x && abs(p.y) <= grass_half.y;
	vec3 col;
	float rough = 0.9;
	if (grass) {
		float band = mod(floor((p.x + grass_half.x) / stripe), 2.0);
		col = mix(grass_a, grass_b, band);
		col *= 0.92 + 0.12 * mix(hash(floor(p * 8.0)), 0.5, smoothstep(0.05, 0.2, length(fwidth(p))));
		float m = max(line_mask(abs(p.x) - grass_half.x + 0.05, 0.1), line_mask(abs(p.y) - grass_half.y + 0.05, 0.1));
		// javelin sector lines from the west end of the grass
		vec2 q = p - vec2(-grass_half.x + 4.0, 0.0);
		float d1 = abs(q.x * sin(0.25) - q.y * cos(0.25));
		float d2 = abs(q.x * sin(-0.25) - q.y * cos(-0.25));
		m = max(m, step(0.0, q.x) * step(q.x, 70.0) * max(line_mask(d1, 0.08), line_mask(d2, 0.08)));
		col = mix(col, line_color, clamp(m, 0.0, 1.0) * 0.9);
	} else {
		col = d_color * (0.94 + 0.08 * mix(hash(floor(p * 40.0)), 0.5, smoothstep(0.01, 0.04, length(fwidth(p)))));
		rough = 0.85;
	}
	ALBEDO = col;
	ROUGHNESS = rough;
	SPECULAR = 0.2;
}
