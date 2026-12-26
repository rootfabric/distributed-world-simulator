shader_type spatial;
render_mode cull_disabled;

// Local natural surface patch used during cutaway views (when the continuous
// planet LOD disc is hidden so it cannot cover the cut cross-section).

uniform sampler2D rock_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D grit_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool clip_enabled = false;
uniform vec4 clip_plane = vec4(0.0, 1.0, 0.0, 1000000.0);

varying vec3 v_field;
varying vec3 v_norm;

void vertex() {
	v_field = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_norm = normalize(mat3(MODEL_MATRIX) * NORMAL);
}

void fragment() {
	if (clip_enabled && dot(v_field, clip_plane.xyz) > clip_plane.w) discard;
	vec3 n = normalize(v_norm);
	if (!FRONT_FACING) n = -n;
	float horiz_w = clamp(1.0 - abs(n.y), 0.0, 1.0);
	vec2 ruv = mix(v_field.xz, vec2(v_field.x + v_field.z, v_field.y), horiz_w);
	vec3 grit = texture(grit_tex, ruv * 0.16).rgb;
	vec3 rock = texture(rock_tex, ruv * 0.08).rgb;
	float slope = clamp(n.y, 0.0, 1.0);
	vec3 grass = vec3(0.25, 0.38, 0.12) * (0.7 + 0.6 * grit.r);
	float strata = 0.86 + 0.14 * sin(v_field.y * 2.3);
	vec3 stone = vec3(0.46, 0.38, 0.29) * (0.65 + 0.8 * rock.r) * strata;
	vec3 col = mix(stone, grass, smoothstep(0.86, 0.96, slope));
	if (!FRONT_FACING) col *= 0.75;
	ALBEDO = col;
	EMISSION = col * 0.28;
	ROUGHNESS = 0.92;
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
}
