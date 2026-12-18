shader_type spatial;
// Textured running shoe (MakeHuman CC0 shoes06): the texture keeps its shading, stitching and sole;
// dark parts take the athlete's shoe colour, the bright stripes / sole take the accent colour.
render_mode cull_back;
uniform sampler2D tex : source_color, filter_linear_mipmap_anisotropic;
uniform vec3 shoe : source_color = vec3(0.32, 0.36, 0.44);
uniform vec3 accent : source_color = vec3(0.92, 0.92, 0.94);
uniform float detail : hint_range(0.0, 1.0) = 1.0;
uniform float sweat : hint_range(0.0, 1.0) = 0.25;

void fragment() {
	vec3 t = texture(tex, UV).rgb;
	float l = dot(t, vec3(0.3, 0.59, 0.11));
	float shade = clamp(pow(l / 0.32, 1.3), 0.25, 1.7);     // keep the mesh / stitch detail readable                // the texture's own shading, relative to its mean
	float bright = smoothstep(0.45, 0.7, l);
	ALBEDO = mix(shoe * shade, accent * clamp(l / 0.75, 0.6, 1.1), bright);
	ROUGHNESS = mix(0.78, 0.68, bright);
	SPECULAR = 0.22;
}
