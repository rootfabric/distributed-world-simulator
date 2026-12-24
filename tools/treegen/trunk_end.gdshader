shader_type spatial;
render_mode cull_disabled, specular_disabled;

void fragment() {
	float radius = length(UV) * 235.0;
	float grain = radius + 0.09 * sin(170.0 * UV.x) + 0.14 * sin(255.0 * UV.y);
	float line = smoothstep(0.6, 0.96, sin(grain * 6.28318));
	line *= 1.0 - smoothstep(0.15, 0.6, fwidth(grain));
	ALBEDO = mix(vec3(0.52, 0.29, 0.13), vec3(0.85, 0.62, 0.36), smoothstep(0.0, 7.0, radius)) - 0.13 * line;
	ROUGHNESS = 1.0;
}
