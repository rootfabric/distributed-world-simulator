shader_type spatial;
render_mode cull_disabled, unshaded;
uniform vec3 tint : source_color;
uniform bool heat;
varying vec3 pos;

void vertex() {
	pos = VERTEX;
}

void fragment() {
	float strip = smoothstep(0.74,0.78,cos(pos.x*5.0-pos.y*3.5));
	float rim = pow(COLOR.b,3.0);
	float damage = clamp(COLOR.r,0.0,1.0);
	ALBEDO = tint*(0.56+0.17*strip+0.20*damage)+vec3(0.50*rim);
	ALPHA = min(1.0,0.44+0.20*strip+0.40*damage+0.48*rim);
	if (heat) {
		ALBEDO = mix(vec3(0.04,0.14,0.22),vec3(1.0,0.33,0.05),damage);
		ALPHA = 1.0;
	}
}
