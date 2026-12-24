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
	// Grazing views otherwise sample coarse mip levels across adjacent species.
	vec2 span = vec2(9.0) / vec2(textureSize(atlas, 0));
	vec4 plant = textureGrad(atlas, UV, clamp(dFdx(UV), -span, span), clamp(dFdy(UV), -span, span));
	// Fade the overhead view at eye level so it cannot cut across the trunk.
	if (UV.x > 0.75) {
		plant.a *= smoothstep(0.32, 0.64, abs(dot(up, VIEW)));
	}
	if (plant.a < 0.29) {
		discard;
	}
	ALBEDO = plant.rgb;
	NORMAL = up;
}
