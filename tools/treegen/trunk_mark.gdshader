shader_type spatial;
render_mode cull_disabled, specular_disabled;

// The trunk mesh is still instanced until the first strike.
uniform sampler2D bark : source_color, filter_linear_mipmap, repeat_enable;
uniform float band;
uniform float damage[24];
uniform float dent;
uniform float bend;
varying vec3 point;

void vertex() {
	point = VERTEX;
}

void fragment() {
	vec3 color = texture(bark, UV).rgb * COLOR.rgb;
	float level = point.y / band;
	int i = int(floor(level + 0.5));
	float d = damage[clamp(i, 0, 23)];
	if (d >= dent && length(point.xz) < 0.115) {
		float fibre = sin(dot(point.xz, vec2(513.0, 317.0))) * 0.56
			+ sin(dot(point.xz, vec2(-196.0, 742.0))) * 0.44;
		float gap = abs(level - float(i) + 0.03 * fibre);
		if (gap < 0.04 + d * 0.18) {
			color = mix(vec3(0.35, 0.16, 0.05), vec3(0.8, 0.53, 0.24), 0.63 + 0.28 * fibre);
			if (d >= bend && gap < 0.05 * d) {
				color *= 0.19;
			}
		}
	}
	ALBEDO = color;
	ROUGHNESS = 1.0;
}
