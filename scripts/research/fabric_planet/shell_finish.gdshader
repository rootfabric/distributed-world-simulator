shader_type spatial;
render_mode cull_disabled, unshaded;
uniform vec3 tint : source_color;
uniform bool heat;
void fragment() {
	vec3 n = normalize(NORMAL);
	if (!FRONT_FACING) n = -n;
	vec3 r = reflect(-VIEW,n);
	float sky = smoothstep(-0.24,0.84,r.y);
	float strip = exp(-pow(abs(r.y-0.48+0.12*r.x)*17.0,2.0));
	float band = exp(-pow(abs(r.y+0.29)*8.0,2.0));
	float light = clamp(dot(n,normalize(vec3(-0.48,0.72,0.54))),0.0,1.0);
	vec3 paint = tint*(0.32+light*0.68+sky*0.29-band*0.16);
	paint += vec3(0.62,0.69,0.8)*(0.08*sky+strip*0.47+pow(1.0-abs(dot(n,VIEW)),3.0)*0.33);
	paint = mix(paint,vec3(0.24+light*0.53),smoothstep(0.67,1.0,COLOR.b));
	if (heat) {
		float d = clamp(COLOR.r*0.75+COLOR.g*2.4,0.0,1.0);
		paint = mix(vec3(0.04,0.15,0.25),vec3(0.03,0.85,0.67),smoothstep(0.0,0.27,d));
		paint = mix(paint,vec3(1.0,0.60,0.06),smoothstep(0.28,0.64,d));
		paint = mix(paint,vec3(1.0,0.05,0.013),smoothstep(0.65,1.0,d));
	}
	ALBEDO = paint;
}
