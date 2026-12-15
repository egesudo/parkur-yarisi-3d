shader_type spatial;
// LED advertising ribbon around the track. UV.x = metres along the ribbon, UV.y = 0..1 up.
// The slogans come from a SubViewport texture; it scrolls slowly.
uniform sampler2D slogans : source_color, filter_linear_mipmap;
uniform float panel_length = 28.0;
uniform float scroll = 1.5;
uniform float energy = 1.6;

void fragment() {
	// the sweep runs anticlockwise, so seen from the track U grows to the LEFT: mirror it
	vec2 uv = vec2(1.0 - fract((UV.x - TIME * scroll) / panel_length), 1.0 - UV.y / 0.95);
	vec3 c = texture(slogans, uv).rgb;
	ALBEDO = c * 0.25;
	EMISSION = c * energy;
	ROUGHNESS = 0.35;
}
