shader_type spatial;
// The stadium's big static surfaces in one shader: part 0 = track, 1 = infield, 2 = stands,
// 3 = LED ad ribbon. One shader instead of four, because a browser (WebGL on Direct3D) spends
// seconds compiling each lit shader; `part` is a uniform, so each material still runs only its
// own branch.
uniform int part = 0;

// --- track: UV.x = s (metres along the measurement line, 0 = finish line), UV.y = d (metres
// outward from the inner kerb). Lines are drawn analytically, so they stay crisp at any distance.
uniform vec3 track_color : source_color = vec3(0.70, 0.27, 0.20);
uniform vec3 apron_color : source_color = vec3(0.60, 0.23, 0.18);
uniform vec3 line_color : source_color = vec3(0.96, 0.96, 0.94);
uniform float lane_width = 1.22;
uniform int lanes = 8;
uniform float line_width = 0.05;
uniform float total = 400.0;
uniform float stagger_400 = 7.67;   // extra start offset per lane for a lane-confined 400 m
uniform float stagger_200 = 3.52;

// --- infield inside the kerb: mowed grass rectangle with a white border, red "D" areas at both
// ends (field-event zones), javelin sector lines. World-space XZ.
uniform vec3 grass_a : source_color = vec3(0.32, 0.56, 0.20);
uniform vec3 grass_b : source_color = vec3(0.38, 0.64, 0.24);
uniform vec3 d_color : source_color = vec3(0.66, 0.26, 0.19);
uniform vec3 field_line_color : source_color = vec3(0.95, 0.95, 0.92);
uniform vec2 grass_half = vec2(42.0, 33.5);
uniform float stripe = 6.0;

// --- grandstands. COLOR.r = 1 on seating surfaces (treads), COLOR.g = sector tint (0..1).
// Seating far from the camera is filled with a "crowd speckle" so the bowl looks packed
// even where the instanced fans are thinned out by the quality preset. Near the camera the
// real (instanced) spectators are visible, so there the seats stay plain: empty seats read as
// seats instead of a rainbow of painted shirts between the people.
uniform vec3 concrete : source_color = vec3(0.56, 0.57, 0.60);
uniform vec3 seat_a : source_color = vec3(0.12, 0.30, 0.66);
uniform vec3 seat_b : source_color = vec3(0.70, 0.12, 0.16);
uniform float fill = 0.85;
uniform float speckle_near = 40.0;    // m: no speckle closer than this, full speckle 30 m further

// --- LED advertising ribbon around the track. UV.x = metres along the ribbon, UV.y = 0..1 up.
// The slogans come from a SubViewport texture; it scrolls slowly.
uniform sampler2D slogans : source_color, filter_linear_mipmap;
uniform float panel_length = 28.0;
uniform float scroll = 1.5;
uniform float energy = 1.6;

varying vec3 wpos;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }

// fw = screen-space derivative of the CONTINUOUS coordinate (not of x, which may jump)
float line_mask(float x, float w, float fw) {
	fw = max(fw, 1e-4);
	return 1.0 - smoothstep(w * 0.5 - fw, w * 0.5 + fw, abs(x));
}

vec3 hsv(float h, float s, float v) {
	vec3 k = clamp(abs(mod(h * 6.0 + vec3(0.0, 4.0, 2.0), 6.0) - 3.0) - 1.0, 0.0, 1.0);
	return v * mix(vec3(1.0), k, s);
}

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void track(vec2 uv, out vec3 col, out float rough, out float spec) {
	float s = uv.x;
	float d = uv.y;
	float track_w = lane_width * float(lanes);
	col = d <= track_w ? track_color : apron_color;
	float fs = fwidth(s);
	float fd = fwidth(d);
	// rubber grain, faded out where a grain cell is smaller than a pixel (no shimmer)
	float g = hash(floor(uv * vec2(60.0, 60.0)));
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
	rough = mix(0.88, 0.55, m);
	spec = 0.25;
}

float field_line(float x, float w) {
	return line_mask(x, w, fwidth(x));
}

void infield(out vec3 col, out float rough, out float spec) {
	vec2 p = wpos.xz;
	bool grass = abs(p.x) <= grass_half.x && abs(p.y) <= grass_half.y;
	rough = 0.9;
	spec = 0.2;
	if (grass) {
		float band = mod(floor((p.x + grass_half.x) / stripe), 2.0);
		col = mix(grass_a, grass_b, band);
		col *= 0.92 + 0.12 * mix(hash(floor(p * 8.0)), 0.5, smoothstep(0.05, 0.2, length(fwidth(p))));
		float m = max(field_line(abs(p.x) - grass_half.x + 0.05, 0.1), field_line(abs(p.y) - grass_half.y + 0.05, 0.1));
		// javelin sector lines from the west end of the grass
		vec2 q = p - vec2(-grass_half.x + 4.0, 0.0);
		float d1 = abs(q.x * sin(0.25) - q.y * cos(0.25));
		float d2 = abs(q.x * sin(-0.25) - q.y * cos(-0.25));
		m = max(m, step(0.0, q.x) * step(q.x, 70.0) * max(field_line(d1, 0.08), field_line(d2, 0.08)));
		col = mix(col, field_line_color, clamp(m, 0.0, 1.0) * 0.9);
	} else {
		col = d_color * (0.94 + 0.08 * mix(hash(floor(p * 40.0)), 0.5, smoothstep(0.01, 0.04, length(fwidth(p)))));
		rough = 0.85;
	}
}

void stands(vec2 uv, vec4 color, vec3 cam, out vec3 col, out float rough) {
	col = concrete * (0.9 + 0.1 * hash(floor(wpos.xz * 3.0)));
	rough = 0.9;
	if (color.r > 0.5) {
		float sector = step(0.5, fract(atan(wpos.z, wpos.x) / 6.28318 * 8.0));
		vec3 seat = mix(seat_a, seat_b, sector);
		vec2 cell = floor(vec2(uv.x / 0.55, uv.y / 0.4));
		float h = hash(cell);
		float far_k = smoothstep(speckle_near, speckle_near + 30.0, length(wpos - cam));
		if (h < fill * far_k) {
			float r2 = hash(cell + 17.3);
			vec3 shirt = hsv(r2, 0.30 + 0.30 * hash(cell + 3.1), 0.40 + 0.40 * hash(cell + 9.7));
			// the top half of a cell reads as a head
			float fy = fract(uv.y / 0.4);
			col = fy > 0.72 ? vec3(0.55, 0.40, 0.30) * (0.6 + 0.6 * r2) : shirt;
		} else {
			col = seat;
		}
		// far away a seat cell is smaller than a pixel: blend to the crowd's average colour
		float cell_px = length(fwidth(vec2(uv.x / 0.55, uv.y / 0.4)));
		vec3 avg = mix(vec3(0.38, 0.36, 0.40), seat, 1.0 - fill * far_k);
		col = mix(col, avg, smoothstep(0.35, 1.0, cell_px));
		rough = 0.8;
	}
}

void fragment() {
	vec3 col;
	float rough;
	float spec = 0.5;
	vec3 emis = vec3(0.0);
	if (part == 0) {
		track(UV, col, rough, spec);
	} else if (part == 1) {
		infield(col, rough, spec);
	} else if (part == 2) {
		stands(UV, COLOR, CAMERA_POSITION_WORLD, col, rough);
	} else {
		// the sweep runs anticlockwise, so seen from the track U grows to the LEFT: mirror it
		vec2 uv = vec2(1.0 - fract((UV.x - TIME * scroll) / panel_length), 1.0 - UV.y / 0.95);
		vec3 c = texture(slogans, uv).rgb;
		col = c * 0.25;
		emis = c * energy;
		rough = 0.35;
	}
	ALBEDO = col;
	ROUGHNESS = rough;
	SPECULAR = spec;
	EMISSION = emis;
}
