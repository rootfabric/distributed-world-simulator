shader_type spatial;
render_mode cull_disabled;
uniform float stress = 0.0;
uniform bool mono = false;
uniform float root_view = 0.0;
uniform float bloom = 1.0;
uniform float previous = 0.0;

void vertex() {
	if (UV.y > previous) {
		VERTEX *= mix(0.92, 1.0, bloom);
	}
}

void fragment() {
	if (UV.x > 0.5 && root_view < 0.5) discard;
	vec3 tissue = mix(COLOR.rgb, vec3(0.74,0.42,0.11),stress * (1.0 - UV.x));
	tissue *= mix(0.67,1.0,UV.y);
	if (root_view > 0.5 && UV.x < 0.5) tissue *= 0.39;
	ALBEDO = mono ? vec3(0.78) : tissue;
	ROUGHNESS = 0.83;
	EMISSION = ALBEDO * 0.105;
}
