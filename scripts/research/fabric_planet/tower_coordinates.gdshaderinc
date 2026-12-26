world = VERTEX;
if (preview_box) {
	// Unit boxes carry the original panel centre and depth scale.
	vec3 size = vec3(length(MODEL_MATRIX[0].xyz), length(MODEL_MATRIX[1].xyz),
		length(MODEL_MATRIX[2].xyz) / abs(INSTANCE_CUSTOM.w));
	if (INSTANCE_CUSTOM.w < 0.0) {
		size.y /= deck_scale;
	}
	world = INSTANCE_CUSTOM.xyz + VERTEX * size;
}
