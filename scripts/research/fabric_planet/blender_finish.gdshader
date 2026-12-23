shader_type spatial;
render_mode cull_disabled, unshaded;
uniform vec3 tint : source_color;
uniform bool heat;
#include "blender_clearcoat.gdshaderinc"
uniform bool glass = false;
void fragment() {
	vec3 paint = lyra_finish(tint, NORMAL, VIEW, glass);
	float light = abs(normalize(NORMAL).y);
	if (!glass) {
		paint = mix(paint,vec3(0.24+light*0.53),smoothstep(0.67,1.0,COLOR.b));
	}
	if (heat) {
		float d = clamp(COLOR.r*0.75+COLOR.g*2.4,0.0,1.0);
		paint = mix(vec3(0.04,0.15,0.25),vec3(0.03,0.85,0.67),smoothstep(0.0,0.27,d));
		paint = mix(paint,vec3(1.0,0.60,0.06),smoothstep(0.28,0.64,d));
		paint = mix(paint,vec3(1.0,0.05,0.013),smoothstep(0.65,1.0,d));
	}
	ALBEDO = paint;
}
