shader_type spatial;
// Athletics track surface. UV.x = s (metres along the measurement line, 0 = finish line),
// UV.y = d (metres outward from the inner kerb). Lines are drawn analytically, so they stay
// crisp at any distance.
uniform vec3 track_color : source_color = vec3(0.70, 0.27, 0.20);
uniform vec3 apron_color : source_color = vec3(0.60, 0.23, 0.18);
uniform vec3 line_color : source_color = vec3(0.96, 0.96, 0.94);
uniform float lane_width = 1.22;
uniform int lanes = 8;
uniform float line_width = 0.05;
uniform float total = 400.0;
uniform float stagger_400 = 7.67;   // extra start offset per lane for a lane-confined 400 m
uniform float stagger_200 = 3.52;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }

// fw = screen-space derivative of the CONTINUOUS coordinate (not of x, which may jump)
float line_mask(float x, float w, float fw) {
	fw = max(fw, 1e-4);
	return 1.0 - smoothstep(w * 0.5 - fw, w * 0.5 + fw, abs(x));
}

void fragment() {
	float s = UV.x;
	float d = UV.y;
	float track_w = lane_width * float(lanes);
	vec3 col = d <= track_w ? track_color : apron_color;
	float fs = fwidth(s);
	float fd = fwidth(d);
	// rubber grain, faded out where a grain cell is smaller than a pixel (no shimmer)
	float g = hash(floor(UV * vec2(60.0, 60.0)));
	col *= 0.93 + 0.1 * mix(g, 0.5, smoothstep(0.008, 0.03, max(fs, fd)));
	float m = 0.0;
	if (d >= -0.03 && d <= track_w + 0.03) {
		float k = round(d / lane_width);
		m = max(m, line_mask(d - k * lane_width, line_width, fd));
		// finish line (s = 0 == total) across every lane
		float sw = mod(s + 0.5 * total, total) - 0.5 * total;
		m = max(m, line_mask(sw, line_width * 1.6, fs));
		// staggered start marks for 400 m and 200 m (short line across each lane)
		float li = clamp(floor(d / lane_width), 0.0, float(lanes) - 1.0);
		float inside = step(0.15, d - li * lane_width) * step(d - li * lane_width, lane_width - 0.15);
		m = max(m, inside * line_mask(s - li * stagger_400, line_width, fs));
		m = max(m, inside * line_mask(s - (total * 0.5 + li * stagger_200), line_width, fs));
		// 100 m relay-zone triangles hinted by short ticks on the lane lines
		float tick = line_mask(mod(s, 100.0) - 50.0, 0.6, fs) * line_mask(d - k * lane_width, 0.2, fd);
		m = max(m, tick);
	}
	col = mix(col, line_color, m);
	ALBEDO = col;
	ROUGHNESS = mix(0.88, 0.55, m);
	SPECULAR = 0.25;
}
