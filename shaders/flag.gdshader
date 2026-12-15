shader_type spatial;
render_mode cull_disabled;
// Waving tricolour flag (PlaneMesh in a MultiMesh). UV.x = 0 at the pole. INSTANCE COLOR =
// stripe 1, INSTANCE_CUSTOM.rgb = stripe 2, the middle stripe is white; .a = phase.
uniform float wave_speed = 3.5;
varying vec3 c1;
varying vec3 c2;

void vertex() {
	c1 = COLOR.rgb;
	c2 = INSTANCE_CUSTOM.rgb;
	float ph = INSTANCE_CUSTOM.a * 6.28318;
	float amp = UV.x * 0.22;
	VERTEX.z += sin(TIME * wave_speed + UV.x * 6.0 + ph) * amp;
	VERTEX.y += sin(TIME * wave_speed * 0.7 + UV.x * 4.0 + ph) * amp * 0.25;
}

void fragment() {
	float v = UV.y;
	ALBEDO = v < 0.333 ? c1 : (v < 0.666 ? vec3(0.95) : c2);
	ROUGHNESS = 0.7;
}
