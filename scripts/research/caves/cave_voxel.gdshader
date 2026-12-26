shader_type spatial;
render_mode cull_disabled;

// Cave stand voxel shader. Geometry comes from the simulation Field + SurfaceNet
// pipeline (FastNet). UV.x = overburden depth in metres (from SurfaceNet),
// UV.y = signed distance to nearest cut sphere surface (metres, <0 inside a
// cut ball). Clipping by cut_sdf matches ground.gdshader's in_cut() boundary
// without per-fragment hash texture lookups.

uniform sampler2D rock_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D grit_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;

uniform vec3 rock_tint : source_color = vec3(0.55, 0.51, 0.45);
uniform float strata_strength = 0.8;
uniform float rock_roughness = 0.86;
uniform float ice_mode = 0.0;
uniform float wet_mode = 0.0;

uniform bool clip_enabled = false;
uniform vec4 clip_plane = vec4(0.0, 1.0, 0.0, 1000000.0);
uniform float cut_margin = 0.29;
uniform bool draw_uncut_patch = false;
uniform float cutaway_fill = 0.05;

varying vec3 v_field;
varying vec3 v_norm_field;
varying float v_depth;
varying float v_cut_sdf;
varying vec4 v_col;

vec3 triplanar(sampler2D tex, vec3 p, vec3 n) {
	vec3 w = pow(abs(n), vec3(4.0));
	w /= max(0.0001, w.x + w.y + w.z);
	return texture(tex, p.zy).rgb * w.x + texture(tex, p.xz).rgb * w.y + texture(tex, p.xy).rgb * w.z;
}

void vertex() {
	v_field = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_norm_field = normalize(mat3(MODEL_MATRIX) * NORMAL);
	v_depth = UV.x;
	v_cut_sdf = UV.y;
	v_col = COLOR;
}

void fragment() {
	if (clip_enabled && dot(v_field, clip_plane.xyz) > clip_plane.w) {
		discard;
	}
	if (!draw_uncut_patch && v_cut_sdf > cut_margin) {
		discard;
	}
	vec3 n = normalize(v_norm_field);
	if (!FRONT_FACING) {
		n = -n;
	}
	vec3 view_w = normalize(INV_VIEW_MATRIX[3].xyz - v_field);
	vec3 rock_tex_c = triplanar(rock_tex, v_field * 0.34, n);
	vec3 grit_c = triplanar(grit_tex, v_field * 0.55, n);
	float strata = sin((v_field.y + v_field.x * 0.16 + grit_c.r * 0.8) * 3.2) * 0.5 + 0.5;
	float fine = rock_tex_c.r * 0.55 + grit_c.r * 0.45;
	vec3 stone = rock_tint * (0.45 + 1.15 * fine);
	stone *= 1.0 - strata_strength * (0.18 * (1.0 - strata));
	vec3 soil_c = vec3(0.34, 0.20, 0.11) * (0.65 + 0.9 * fine);
	float rock_mix = smoothstep(0.06, 0.40, v_col.a) * smoothstep(0.25, 1.8, v_depth);
	vec3 albedo = mix(soil_c, stone, rock_mix);
	if (draw_uncut_patch) {
		float grass = smoothstep(0.72, 0.94, n.y) * (1.0 - smoothstep(0.2, 1.5, v_depth));
		albedo = mix(albedo, vec3(0.24, 0.34, 0.13) * (0.8 + 0.5 * grit_c.r), grass);
	}
	float rim = pow(1.0 - clamp(dot(n, view_w), 0.0, 1.0), 2.0);
	if (ice_mode > 0.01) {
		albedo = mix(albedo, vec3(0.42, 0.70, 0.92) * (0.55 + 0.8 * fine), ice_mode * 0.85);
	}
	ALBEDO = albedo;
	ROUGHNESS = clamp(rock_roughness - ice_mode * 0.45 - wet_mode * 0.3, 0.15, 1.0);
	SPECULAR = mix(0.35, 0.85, ice_mode);
	EMISSION = albedo * (cutaway_fill + ice_mode * (0.06 + 0.08 * rim));
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
}
