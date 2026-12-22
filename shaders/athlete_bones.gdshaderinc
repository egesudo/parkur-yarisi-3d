// Skinning in the athlete's own vertex shader (scripts/runner/gpu_skin.gd). The engine skins a mesh
// in a pass of its own for every surface, which in a browser (WebGL2 through ANGLE) cost about as
// much as all the rest of the athletes together. Bone matrices: bone_tex, 3 texels (rows of a 3x4
// matrix) per bone. Per vertex: CUSTOM0 bone indices, CUSTOM1 weights (scripts/import/athlete_import.gd).
// Without gpu_skin the engine has skinned VERTEX already (models that have no GpuSkin).
uniform bool gpu_skin = false;
uniform sampler2D bone_tex : filter_nearest, repeat_disable;

void skin_rows(vec4 idx, vec4 w, out vec4 r0, out vec4 r1, out vec4 r2) {
	r0 = vec4(0.0); r1 = vec4(0.0); r2 = vec4(0.0);
	for (int k = 0; k < 4; k++) {
		if (w[k] > 0.0) {
			int b = int(idx[k] + 0.5) * 3;
			r0 += texelFetch(bone_tex, ivec2(b, 0), 0) * w[k];
			r1 += texelFetch(bone_tex, ivec2(b + 1, 0), 0) * w[k];
			r2 += texelFetch(bone_tex, ivec2(b + 2, 0), 0) * w[k];
		}
	}
}

#define SKIN_VERTEX if (gpu_skin) { vec4 _r0, _r1, _r2; skin_rows(CUSTOM0, CUSTOM1, _r0, _r1, _r2); \
	VERTEX = vec3(dot(_r0, vec4(VERTEX, 1.0)), dot(_r1, vec4(VERTEX, 1.0)), dot(_r2, vec4(VERTEX, 1.0))); \
	NORMAL = normalize(vec3(dot(_r0.xyz, NORMAL), dot(_r1.xyz, NORMAL), dot(_r2.xyz, NORMAL))); \
	TANGENT = normalize(vec3(dot(_r0.xyz, TANGENT), dot(_r1.xyz, TANGENT), dot(_r2.xyz, TANGENT))); \
	BINORMAL = normalize(vec3(dot(_r0.xyz, BINORMAL), dot(_r1.xyz, BINORMAL), dot(_r2.xyz, BINORMAL))); }
