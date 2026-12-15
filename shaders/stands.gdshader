shader_type spatial;
// Grandstands. COLOR.r = 1 on seating surfaces (treads), COLOR.g = sector tint (0..1).
// Seating far from the camera is filled with a "crowd speckle" so the bowl looks packed
// even where the instanced fans are thinned out by the quality preset. Near the camera the
// real (instanced) spectators are visible, so there the seats stay plain: empty seats read as
// seats instead of a rainbow of painted shirts between the people.
uniform vec3 concrete : source_color = vec3(0.56, 0.57, 0.60);
uniform vec3 seat_a : source_color = vec3(0.12, 0.30, 0.66);
uniform vec3 seat_b : source_color = vec3(0.70, 0.12, 0.16);
uniform float fill = 0.85;
uniform float speckle_near = 40.0;    // m: no speckle closer than this, full speckle 30 m further

varying vec3 wpos;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
vec3 hsv(float h, float s, float v) {
	vec3 k = clamp(abs(mod(h * 6.0 + vec3(0.0, 4.0, 2.0), 6.0) - 3.0) - 1.0, 0.0, 1.0);
	return v * mix(vec3(1.0), k, s);
}

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 col = concrete * (0.9 + 0.1 * hash(floor(wpos.xz * 3.0)));
	float rough = 0.9;
	if (COLOR.r > 0.5) {
		float sector = step(0.5, fract(atan(wpos.z, wpos.x) / 6.28318 * 8.0));
		vec3 seat = mix(seat_a, seat_b, sector);
		vec2 cell = floor(vec2(UV.x / 0.55, UV.y / 0.4));
		float h = hash(cell);
		float far_k = smoothstep(speckle_near, speckle_near + 30.0, length(wpos - CAMERA_POSITION_WORLD));
		if (h < fill * far_k) {
			float r2 = hash(cell + 17.3);
			vec3 shirt = hsv(r2, 0.30 + 0.30 * hash(cell + 3.1), 0.40 + 0.40 * hash(cell + 9.7));
			// the top half of a cell reads as a head
			float fy = fract(UV.y / 0.4);
			col = fy > 0.72 ? vec3(0.55, 0.40, 0.30) * (0.6 + 0.6 * r2) : shirt;
		} else {
			col = seat;
		}
		// far away a seat cell is smaller than a pixel: blend to the crowd's average colour
		float cell_px = length(fwidth(vec2(UV.x / 0.55, UV.y / 0.4)));
		vec3 avg = mix(vec3(0.38, 0.36, 0.40), seat, 1.0 - fill * far_k);
		col = mix(col, avg, smoothstep(0.35, 1.0, cell_px));
		rough = 0.8;
	}
	ALBEDO = col;
	ROUGHNESS = rough;
}
