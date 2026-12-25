shader_type spatial;
render_mode cull_disabled, unshaded;

// Baked cross-section of the exact simulation voxel density field at the cut
// plane. Unshaded so geological colours and cavity outlines are exact and
// readable; transparent cells (alpha 0) are discarded to reveal the real
// voxel cave interior behind the section.

uniform sampler2D cap_tex : source_color, filter_linear, repeat_disable;

varying vec2 v_uv;

void vertex() {
	v_uv = UV;
}

void fragment() {
	vec4 c = texture(cap_tex, v_uv);
	if (c.a < 0.5) discard;
	ALBEDO = c.rgb;
}
