shader_type spatial;
render_mode cull_disabled;
uniform vec4 paint : source_color;
uniform float glow;
#include "blender_clearcoat.gdshaderinc"
uniform bool smooth_body = false;
uniform int finish = 0;
#include "blender_cage.gdshaderinc"

void vertex() {
	vec4 q = bent_vertex(VERTEX);
	VERTEX = q.xyz;
	intensity = q.w;
}

void fragment() {
	vec3 n = cross(dFdx(VERTEX),dFdy(VERTEX));
	if (smooth_body && intensity<0.001) {
		NORMAL = dot(NORMAL,VIEW)<0.0 ? -NORMAL : NORMAL;
	} else if (dot(n,n)>1e-15) {
		n = normalize(n);
		NORMAL = dot(n,VIEW)<0.0 ? -n : n;
	}
	vec3 ramp = mix(vec3(0.04,0.20,0.32),vec3(0.03,0.94,0.82),smoothstep(0.0,0.3,intensity));
	ramp = mix(ramp,vec3(1.0,0.69,0.08),smoothstep(0.3,0.6,intensity));
	ramp = mix(ramp,vec3(1.0,0.06,0.01),smoothstep(0.6,0.96,intensity));
	ALBEDO = heat ? ramp : paint.rgb;
	EMISSION = heat ? ramp*0.25 : paint.rgb*glow;
	ROUGHNESS = 0.48;
	METALLIC = 0.18;
	if (!heat && finish != 0) {
		ALBEDO = vec3(0.0);
		METALLIC = 0.0;
		SPECULAR = 0.0;
		EMISSION = lyra_finish(paint.rgb,NORMAL,VIEW,finish == 2);
	}
}
