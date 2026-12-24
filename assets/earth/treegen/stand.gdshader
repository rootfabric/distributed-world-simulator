shader_type spatial;
render_mode cull_disabled, specular_disabled;

// One MultiMesh per patch. Each row contains three side views and the crown.
uniform sampler2D atlas : source_color, filter_linear_mipmap, repeat_disable;
varying vec3 up;

void vertex() {
	UV.y = (UV.y + INSTANCE_CUSTOM.x) / 6.0;
	up = normalize(MODELVIEW_MATRIX[1].xyz);
}

void fragment() {
	vec4 plant = texture(atlas, UV);
	if (plant.a < 0.29) {
		discard;
	}
	ALBEDO = plant.rgb;
	NORMAL = up;
}
